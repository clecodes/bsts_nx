defmodule BstsSite.Demos.Limiter do
  @moduledoc """
  A small counting semaphore around the MCMC demo tiers.

  Instant-tier demos (filter lane, milliseconds) run unguarded. Anything that
  samples (hundreds of milliseconds to seconds) must pass through here so a
  burst of visitors degrades to a polite "busy" message instead of a pegged
  machine.

  Slot lifetime is owned by the Limiter itself: every acquire monitors the
  calling process, so a slot is reclaimed even when a LiveView (and the
  `start_async` task linked to it) dies mid-fit. The explicit release in
  `run/2` stays as the fast path for prompt turnaround; the monitor is the
  safety net.

  On top of the global cap, each client (identified by whatever term the
  caller passes as `:client`, typically an IP) is limited to
  `max_per_client` concurrent slots (default 1) — so one greedy client
  competes with itself instead of starving everyone else. The `:anonymous`
  client id (the default when no `:client` is given) is exempt from the
  per-client check and only counts against the global cap, as before.
  """

  use GenServer

  @max_concurrent 3
  @max_per_client 1

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Runs `fun` if a slot is free, returning `{:ok, result}`; otherwise `:busy`.
  The slot is released even if `fun` raises, and reclaimed via monitor if the
  calling process dies mid-run.

  `opts_or_server` accepts either:

    * a server name/pid (backward-compatible `run/2` — client defaults to
      `:anonymous`, counted only under the global cap), or
    * a keyword list with `:server` (default `__MODULE__`) and `:client`
      (default `:anonymous`).
  """
  def run(fun, opts_or_server \\ [])

  def run(fun, server)
      when is_function(fun, 0) and (is_atom(server) or is_pid(server)) do
    do_run(fun, server, :anonymous)
  end

  def run(fun, opts) when is_function(fun, 0) and is_list(opts) do
    server = Keyword.get(opts, :server, __MODULE__)
    client = Keyword.get(opts, :client, :anonymous)
    do_run(fun, server, client)
  end

  defp do_run(fun, server, client) do
    case GenServer.call(server, {:acquire, client}) do
      {:ok, ref} ->
        try do
          {:ok, fun.()}
        after
          GenServer.cast(server, {:release, ref})
        end

      :busy ->
        :busy
    end
  end

  @impl true
  def init(opts) do
    {:ok,
     %{
       used: 0,
       max: Keyword.get(opts, :max, @max_concurrent),
       max_per_client: Keyword.get(opts, :max_per_client, @max_per_client),
       holders: %{},
       clients: %{}
     }}
  end

  @impl true
  def handle_call({:acquire, client}, {pid, _tag}, %{used: used, max: max} = state)
      when used < max do
    count = Map.get(state.clients, client, 0)

    if client != :anonymous and count >= state.max_per_client do
      {:reply, :busy, state}
    else
      ref = Process.monitor(pid)

      clients =
        if client == :anonymous,
          do: state.clients,
          else: Map.put(state.clients, client, count + 1)

      {:reply, {:ok, ref},
       %{
         state
         | used: used + 1,
           holders: Map.put(state.holders, ref, {pid, client}),
           clients: clients
       }}
    end
  end

  def handle_call({:acquire, _client}, _from, state), do: {:reply, :busy, state}

  @impl true
  def handle_cast({:release, ref}, state) do
    # Released by acquisition, not by pid: a nested `run/2` in the same process
    # must not free the slot its caller still holds.
    case Map.fetch(state.holders, ref) do
      {:ok, {_pid, client}} ->
        # Demonitor with :flush BEFORE decrementing so a late :DOWN for this
        # ref can never double-release the slot.
        Process.demonitor(ref, [:flush])
        {:noreply, release_slot(state, ref, client)}

      :error ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.fetch(state.holders, ref) do
      {:ok, {_pid, client}} -> {:noreply, release_slot(state, ref, client)}
      :error -> {:noreply, state}
    end
  end

  # Drops the holder entry, decrements the global count, and decrements (or
  # drops entirely, at zero) the per-client count. `:anonymous` clients were
  # never added to `clients`, so they are left untouched here too.
  defp release_slot(state, ref, client) do
    clients =
      if client == :anonymous do
        state.clients
      else
        case Map.get(state.clients, client) do
          count when is_integer(count) and count > 1 -> Map.put(state.clients, client, count - 1)
          _ -> Map.delete(state.clients, client)
        end
      end

    %{state | used: state.used - 1, holders: Map.delete(state.holders, ref), clients: clients}
  end
end
