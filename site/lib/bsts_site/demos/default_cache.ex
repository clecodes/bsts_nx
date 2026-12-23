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
        value = warm_then_run(fun)
        :persistent_term.put(pt_key, value)
        {:miss, value}

      value ->
        {:hit, tag_cached_execution(value)}
    end
  end

  @doc """
  Reads a cached default without computing it. Returns `{:ok, value}` (tagged
  `cached: true` like any other hit) or `:miss`. Used by the sampling pages,
  whose defaults are too slow to compute inside `mount/3`.
  """
  @spec peek(term()) :: {:ok, term()} | :miss
  def peek(key) do
    case :persistent_term.get({__MODULE__, key}, :__miss__) do
      :__miss__ -> :miss
      value -> {:ok, tag_cached_execution(value)}
    end
  end

  @doc "Stores an already computed default. Same rules as `get/2`: defaults only."
  @spec put(term(), term()) :: :ok
  def put(key, value), do: :persistent_term.put({__MODULE__, key}, value)

  @doc """
  Runs `fun` for a value whose `:execution` timing will be shown to visitors.

  Under a defn compiler the first call of a kernel pays JIT compilation, which
  would put a compile time in the "computed live in N ms" badge. So the first
  call is thrown away and the second one is kept. Under the interpreting
  evaluator there is nothing to warm, and `fun` runs once.
  """
  @spec warm_then_run((-> result)) :: result when result: var
  def warm_then_run(fun) when is_function(fun, 0) do
    if jit?(), do: fun.()
    fun.()
  end

  @doc "True when a defn compiler (EXLA) is configured for this server."
  def jit? do
    Application.get_env(:nx, :default_defn_options, [])[:compiler] != nil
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

  # Execution metadata lives under `:execution`, or under any key that starts
  # with it (`:execution_fit`, `:execution_checks`) on pages that time two
  # stages separately.
  defp tag_own_execution(%{__struct__: _} = struct), do: struct

  defp tag_own_execution(map) do
    Map.new(map, fn
      {key, execution} when is_atom(key) and is_map(execution) ->
        if String.starts_with?(Atom.to_string(key), "execution") do
          {key, Map.put(execution, :cached, true)}
        else
          {key, execution}
        end

      pair ->
        pair
    end)
  end

  defp tag_nested_execution(%{__struct__: _} = struct), do: struct

  defp tag_nested_execution(map) do
    Map.new(map, fn
      {key, nested} when is_map(nested) -> {key, tag_own_execution(nested)}
      pair -> pair
    end)
  end
end
