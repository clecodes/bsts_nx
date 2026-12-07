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
  import Phoenix.LiveView, only: [connected?: 1, get_connect_info: 2, start_async: 3]
  require Logger

  alias BstsSite.Demos.DefaultCache

  @doc """
  Opens a sampling page with its default result already drawn.

  The default fit is deterministic (fixed seeds, default parameters), so it is
  the same for every visitor. On a cache hit the result is applied straight
  away. On a miss the connected mount starts the page's ordinary limiter-gated
  run and `handle_result/3` stores the outcome for the next visitor. Mount
  never blocks on a fit and never bypasses the limiter.

  Options:

    * `:key` (required): the `start_async` key the page already handles
    * `:work` (required): `(-> result)`, the default-parameter fit
    * `:apply_cached` (required): `(socket, result) -> socket`
    * `:running_flag` (default `:running`)
  """
  def open_with_default(socket, cache_key, opts) do
    case DefaultCache.peek(cache_key) do
      {:ok, result} ->
        Keyword.fetch!(opts, :apply_cached).(socket, result)

      :miss ->
        if connected?(socket) do
          socket
          |> assign(default_cache_key: cache_key)
          |> run_guarded(
            Keyword.fetch!(opts, :key),
            Keyword.get(opts, :running_flag, :running),
            Keyword.fetch!(opts, :work)
          )
        else
          socket
        end
    end
  end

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
      client = socket.assigns.client_id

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

  @doc """
  Captures connection information while LiveView is mounting so later events
  can use the client identifier without reading mount-only socket metadata.
  """
  def on_mount(:default, _params, _session, socket) do
    {:cont, assign(socket, client_id: client_id(socket))}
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

    # A run started by `open_with_default/3` is the default fit. It is stored
    # only if it is still the answer to the question on the page (not stale).
    default_key = socket.assigns[:default_cache_key]
    socket = assign(socket, default_cache_key: nil)

    case outcome do
      {:ok, :busy} ->
        assign(socket, [{running_flag, false}, {:busy, true}])

      {:ok, result} ->
        if stale?.(result, socket) do
          assign(socket, [{running_flag, false}])
        else
          if default_key, do: DefaultCache.put(default_key, result)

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
