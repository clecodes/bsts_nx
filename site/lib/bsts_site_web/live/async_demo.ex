defmodule BstsSiteWeb.AsyncDemo do
  @moduledoc """
  Shared control flow for Limiter-gated MCMC demos.

  `run_guarded/4` starts the async fit unless one is already running.
  `handle_result/3` folds the three async outcomes:

    * `{:ok, :busy}`    — semaphore full → `busy: true` (polite card)
    * `{:ok, result}`   — success → caller's `apply_result` callback, after an
      optional `stale?` check (result answers a question the page stopped asking)
    * `{:exit, reason}` — the fit CRASHED → logged with the page + reason,
      rendered as `error: true` (distinct from busy)
  """
  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [get_connect_info: 2, start_async: 3]
  require Logger

  @doc """
  Starts the async fit unless one is already running (per `running_flag`).

  Clears `busy`/`error` and sets `running_flag: true` before starting. If a
  run is already in flight, returns the socket unchanged (the caller's
  trigger event effectively no-ops). The fit is limiter-gated per client id
  (see `client_id/1`) so a single greedy client cannot pin every global slot.
  """
  def run_guarded(socket, key, running_flag \\ :running, work) do
    if socket.assigns[running_flag] do
      socket
    else
      {client, socket} = ensure_client_id(socket)

      socket
      |> assign([{running_flag, true}, {:busy, false}, {:error, false}])
      |> start_async(key, fn ->
        case BstsSite.Demos.Limiter.run(work, client: client) do
          {:ok, result} -> result
          :busy -> :busy
        end
      end)
    end
  end

  # Caches the derived client id in an assign on first use — connect info is
  # cheap to read but there is no reason to re-derive it on every click.
  defp ensure_client_id(socket) do
    case socket.assigns[:client_id] do
      nil ->
        client = client_id(socket)
        {client, assign(socket, client_id: client)}

      client ->
        {client, socket}
    end
  end

  @doc """
  Derives a per-client identifier from the socket's connect info, for
  Limiter fairness.

  Prefers the `fly-client-ip` header Fly's proxy sets on the real deploy;
  falls back to the raw peer address (the only signal available on
  localhost, or when `:x_headers` carries no such header). Falls back to
  `:anonymous` when connect info exposes neither — e.g. in tests, where
  `:anonymous` is exempt from the per-client cap and only counts against the
  Limiter's global cap, same as before this fairness feature existed.
  """
  def client_id(socket) do
    with headers when is_list(headers) <- get_connect_info(socket, :x_headers),
         {_, ip} <- List.keyfind(headers, "fly-client-ip", 0) do
      ip
    else
      _ ->
        case get_connect_info(socket, :peer_data) do
          %{address: addr} -> addr |> :inet.ntoa() |> to_string()
          _ -> :anonymous
        end
    end
  end

  @doc """
  Folds a `handle_async/3` outcome into socket assigns.

  Options:

    * `:page` (required) — module name, used in the crash log line
    * `:apply_result` (required) — `(socket, result) -> socket`, the page's
      existing success-assign logic, called only for non-stale successes
    * `:running_flag` (default `:running`)
    * `:stale?` — `(result, socket) -> boolean`, defaults to always-fresh
  """
  def handle_result(socket, outcome, opts) do
    running_flag = Keyword.get(opts, :running_flag, :running)
    stale? = Keyword.get(opts, :stale?, fn _result, _socket -> false end)
    apply_result = Keyword.fetch!(opts, :apply_result)
    page = Keyword.fetch!(opts, :page)

    case outcome do
      {:ok, :busy} ->
        assign(socket, [{running_flag, false}, {:busy, true}])

      {:ok, result} ->
        if stale?.(result, socket) do
          assign(socket, [{running_flag, false}])
        else
          socket
          |> assign([{running_flag, false}, {:busy, false}])
          |> apply_result.(result)
        end

      {:exit, reason} ->
        Logger.error("demo fit crashed page=#{inspect(page)} reason=#{inspect(reason)}")
        assign(socket, [{running_flag, false}, {:busy, false}, {:error, true}])
    end
  end
end
