defmodule BstsSite.Demos.DefaultCache do
  @moduledoc """
  Lazy, process-independent memoization for deterministic demo defaults.

  Every demo's default figure is computed from fixed seeds, so the result is
  identical for every visitor. First reader computes and stores; later
  readers (including the disconnected static render and the WebSocket mount
  of the same visit) get a `:persistent_term` read.

  Only cache values derived from compile-time constants — never anything
  derived from user params. A duplicate concurrent first-compute is benign
  (both writers store the same deterministic value).

  Because a cache hit hands a *later* visitor the *first* visitor's
  wall-clock timing, `get/2` (via `fetch/2`) tags every `:execution`
  metadata map in the returned value with `cached: true` on a hit — never
  on a miss. `BstsSiteWeb.Story.exec_badge/1` reads that flag so the "computed
  live on this server" badge never claims a cache hit was computed live for
  the current visitor. See `tag_cached_execution/1`.
  """

  @spec get(term(), (-> result)) :: result when result: var
  def get(key, fun) when is_function(fun, 0) do
    {_status, value} = fetch(key, fun)
    value
  end

  @doc """
  Like `get/2`, but also reports whether `value` came from the cache
  (`:hit`) or was just computed and stored (`:miss`).

  On a hit, every `:execution` map in `value` — at the top level, or nested
  one level down — is tagged `cached: true` (see `tag_cached_execution/1`).
  The value stored in `:persistent_term` is never mutated; tagging happens
  fresh on each read, so a miss's freshly computed value is never tagged.
  """
  @spec fetch(term(), (-> result)) :: {:hit | :miss, result} when result: var
  def fetch(key, fun) when is_function(fun, 0) do
    pt_key = {__MODULE__, key}

    case :persistent_term.get(pt_key, :__miss__) do
      :__miss__ ->
        value = fun.()
        :persistent_term.put(pt_key, value)
        {:miss, value}

      value ->
        {:hit, tag_cached_execution(value)}
    end
  end

  @doc """
  Marks every `:execution` metadata map found in `value` as `cached: true`
  — checking the top level of `value` itself, and one level down into any
  map-valued entries. Non-map values, and maps with no `:execution` key at
  either level, pass through unchanged.

  Implemented once here (rather than per LiveView) so every cached mount
  gets honest badge wording for free.
  """
  @spec tag_cached_execution(value) :: value when value: var
  def tag_cached_execution(value) when is_map(value) do
    value
    |> tag_own_execution()
    |> tag_nested_execution()
  end

  def tag_cached_execution(value), do: value

  defp tag_own_execution(%{execution: execution} = map) when is_map(execution) do
    %{map | execution: Map.put(execution, :cached, true)}
  end

  defp tag_own_execution(map), do: map

  defp tag_nested_execution(map) do
    Map.new(map, fn
      {key, %{execution: execution} = nested} when is_map(execution) ->
        {key, %{nested | execution: Map.put(execution, :cached, true)}}

      pair ->
        pair
    end)
  end
end
