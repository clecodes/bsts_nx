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
  import Phoenix.LiveView, only: [start_async: 3]
  require Logger

  @doc """
  Starts the async fit unless one is already running (per `running_flag`).

  Clears `busy`/`error` and sets `running_flag: true` before starting. If a
  run is already in flight, returns the socket unchanged (the caller's
  trigger event effectively no-ops).
  """
  def run_guarded(socket, key, running_flag \\ :running, work) do
    if socket.assigns[running_flag] do
      socket
    else
      socket
      |> assign([{running_flag, true}, {:busy, false}, {:error, false}])
      |> start_async(key, fn ->
        case BstsSite.Demos.Limiter.run(work) do
          {:ok, result} -> result
          :busy -> :busy
        end
      end)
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
