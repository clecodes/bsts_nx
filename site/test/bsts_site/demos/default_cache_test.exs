defmodule BstsSite.Demos.DefaultCacheTest do
  use ExUnit.Case, async: true

  alias BstsSite.Demos.DefaultCache
  alias BstsSite.Demos.Scenarios

  test "computes on first call and returns the stored value on later calls" do
    key = {:test, make_ref()}
    counter = :counters.new(1, [])

    compute = fn ->
      :counters.add(counter, 1, 1)
      :computed
    end

    assert DefaultCache.get(key, compute) == :computed
    assert DefaultCache.get(key, compute) == :computed
    assert DefaultCache.get(key, compute) == :computed

    assert :counters.get(counter, 1) == 1
  end

  test "distinct keys don't collide" do
    key_a = {:test, make_ref()}
    key_b = {:test, make_ref()}

    assert DefaultCache.get(key_a, fn -> :value_a end) == :value_a
    assert DefaultCache.get(key_b, fn -> :value_b end) == :value_b

    # Re-reading each key still returns its own value, not the other's.
    assert DefaultCache.get(key_a, fn -> :wrong end) == :value_a
    assert DefaultCache.get(key_b, fn -> :wrong end) == :value_b
  end

  test "Scenarios.hero/2 is deterministic across calls, protecting the cache's core assumption" do
    assert Scenarios.hero(12, 4) == Scenarios.hero(12, 4)
  end

  describe "fetch/2" do
    test "reports :miss on the first read and :hit on every read after" do
      key = {:test, make_ref()}

      assert {:miss, :computed} = DefaultCache.fetch(key, fn -> :computed end)
      assert {:hit, :computed} = DefaultCache.fetch(key, fn -> :should_not_run end)
      assert {:hit, :computed} = DefaultCache.fetch(key, fn -> :should_not_run end)
    end

    test "a hit tags a top-level :execution map with cached: true; a miss does not" do
      key = {:test, make_ref()}
      compute = fn -> %{execution: %{method_used: :scalar_forecast_filter, elapsed_ms: 6}} end

      assert {:miss, %{execution: miss_execution}} = DefaultCache.fetch(key, compute)
      refute Map.has_key?(miss_execution, :cached)

      assert {:hit, %{execution: hit_execution}} = DefaultCache.fetch(key, compute)
      assert hit_execution.cached == true
      assert hit_execution.method_used == :scalar_forecast_filter
      assert hit_execution.elapsed_ms == 6
    end

    test "a hit tags an :execution map nested one level down; a miss does not" do
      key = {:test, make_ref()}

      compute = fn ->
        %{demo: %{execution: %{method_used: :rts_smoother, elapsed_ms: 3}}, prepared: %{}}
      end

      assert {:miss, %{demo: %{execution: miss_execution}}} = DefaultCache.fetch(key, compute)
      refute Map.has_key?(miss_execution, :cached)

      assert {:hit, %{demo: %{execution: hit_execution}}} = DefaultCache.fetch(key, compute)
      assert hit_execution.cached == true
    end

    test "leaves values with no :execution map untouched on a hit" do
      key = {:test, make_ref()}
      compute = fn -> %{foo: :bar} end

      assert {:miss, %{foo: :bar}} = DefaultCache.fetch(key, compute)
      assert {:hit, %{foo: :bar}} = DefaultCache.fetch(key, compute)
    end
  end

  describe "get/2 tagging (compatibility API)" do
    test "the first call's value is untagged; later calls come back tagged cached: true" do
      key = {:test, make_ref()}
      compute = fn -> %{execution: %{method_used: :elixir_mcmc, elapsed_ms: 42}} end

      first = DefaultCache.get(key, compute)
      refute Map.has_key?(first.execution, :cached)

      second = DefaultCache.get(key, compute)
      assert second.execution.cached == true
    end
  end

  describe "peek/1 and put/2" do
    test "peek reports :miss without computing, then serves what put stored, tagged cached" do
      key = {:peek_put, System.unique_integer()}
      assert DefaultCache.peek(key) == :miss

      :ok = DefaultCache.put(key, %{execution: %{elapsed_ms: 5}, value: 1})

      assert {:ok, %{execution: %{elapsed_ms: 5, cached: true}, value: 1}} =
               DefaultCache.peek(key)
    end

    test "a hit tags every execution-prefixed map, such as the diagnostics page's two stages" do
      key = {:two_stage, System.unique_integer()}

      :ok =
        DefaultCache.put(key, %{
          execution_fit: %{elapsed_ms: 3},
          execution_checks: %{elapsed_ms: 9},
          checks: %{passed: 5}
        })

      assert {:ok, hit} = DefaultCache.peek(key)
      assert hit.execution_fit.cached
      assert hit.execution_checks.cached
      assert hit.checks == %{passed: 5}
    end
  end

  test "warm_then_run/1 runs once under the interpreting evaluator used in tests" do
    counter = :counters.new(1, [])

    assert DefaultCache.warm_then_run(fn ->
             :counters.add(counter, 1, 1)
             :done
           end) == :done

    assert :counters.get(counter, 1) == 1
  end
end
