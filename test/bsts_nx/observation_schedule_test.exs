defmodule BstsNx.ObservationScheduleTest do
  use ExUnit.Case, async: true

  alias BstsNx.ObservationSchedule
  alias BstsNx.ModelSpec
  alias BstsNx.GibbsSampler
  alias BstsNx.Components

  test "static schedule applies one observation matrix at every step" do
    schedule = ObservationSchedule.static(Nx.tensor([1.0, 0.0], type: {:f, 64}))

    matrices = ObservationSchedule.matrices(schedule, 3)

    assert length(matrices) == 3

    Enum.each(matrices, fn matrix ->
      assert Nx.shape(matrix) == {1, 2}
      assert Nx.to_flat_list(matrix) == [1.0, 0.0]
    end)
  end

  test "static schedule exposes one canonical batched tensor" do
    schedule = ObservationSchedule.static(Nx.tensor([1.0, 0.0], type: {:f, 64}))

    tensor = ObservationSchedule.tensor(schedule, 2)

    assert Nx.shape(tensor) == {2, 1, 2}
    assert Nx.to_flat_list(tensor) == [1.0, 0.0, 1.0, 0.0]
  end

  test "constructors reject unsupported tensor ranks with schedule errors" do
    assert_raise ArgumentError, ~r/static observation schedule.*rank 3/, fn ->
      ObservationSchedule.static(Nx.broadcast(1.0, {2, 1, 1}))
    end

    assert_raise ArgumentError, ~r/time-varying observation schedule.*rank 0/, fn ->
      ObservationSchedule.time_varying(Nx.tensor(1.0))
    end
  end

  test "time-varying schedule preserves one observation matrix per step" do
    schedule =
      ObservationSchedule.time_varying(Nx.tensor([[1.0, 0.0], [1.0, 0.5]], type: {:f, 64}))

    [first, second] = ObservationSchedule.matrices(schedule, 2)

    assert Nx.shape(first) == {1, 2}
    assert Nx.shape(second) == {1, 2}
    assert Nx.to_flat_list(first) == [1.0, 0.0]
    assert Nx.to_flat_list(second) == [1.0, 0.5]
  end

  test "time-varying schedule accepts a list of row tensors" do
    schedule =
      ObservationSchedule.time_varying([
        Nx.tensor([[1.0, 0.0]], type: {:f, 64}),
        Nx.tensor([1.0, 0.5], type: {:f, 64})
      ])

    assert schedule
           |> ObservationSchedule.matrices(2)
           |> Enum.map(&Nx.to_flat_list/1) == [[1.0, 0.0], [1.0, 0.5]]
  end

  test "time-varying schedule rejects empty and inconsistent matrix lists" do
    assert_raise ArgumentError, ~r/time-varying observation schedule must be non-empty/, fn ->
      ObservationSchedule.time_varying([])
    end

    assert_raise ArgumentError, ~r/same shape/, fn ->
      ObservationSchedule.time_varying([
        Nx.tensor([[1.0, 0.0]]),
        Nx.tensor([[1.0]])
      ])
    end
  end

  test "schedule metadata distinguishes unbounded static and finite time-varying coverage" do
    static = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))
    varying = ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5]]))

    assert ObservationSchedule.kind(static) == :static
    assert ObservationSchedule.steps(static) == :unbounded
    assert ObservationSchedule.state_dim(static) == 2
    assert ObservationSchedule.observation_dim(static) == 1

    assert ObservationSchedule.kind(varying) == :time_varying
    assert ObservationSchedule.steps(varying) == 2
    assert ObservationSchedule.state_dim(varying) == 1
    assert ObservationSchedule.observation_dim(varying) == 1
  end

  test "time-varying schedule rejects a mismatched requested length" do
    schedule = ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5]]))

    assert_raise ArgumentError, ~r/covers 2 steps.*requested 3/, fn ->
      ObservationSchedule.matrices(schedule, 3)
    end
  end

  test "slice selects a covered time-varying period" do
    schedule =
      ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.8], [1.2], [0.9]], type: {:f, 64}))

    selected = ObservationSchedule.slice(schedule, 1, 2)

    assert selected
           |> ObservationSchedule.matrices(2)
           |> Enum.map(&Nx.to_flat_list/1) == [[0.8], [1.2]]
  end

  test "slice keeps a static schedule valid for the selected period" do
    schedule = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))

    selected = ObservationSchedule.slice(schedule, 12, 3)

    assert selected
           |> ObservationSchedule.matrices(3)
           |> Enum.map(&Nx.to_flat_list/1) == [[1.0, 0.0], [1.0, 0.0], [1.0, 0.0]]
  end

  test "model specifications accept an explicit observation schedule" do
    schedule = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))

    spec = %ModelSpec{
      f: Nx.eye(2),
      h: schedule,
      x0: Nx.tensor([0.0, 0.0]),
      p0: Nx.eye(2),
      obs_var: 1.0,
      q_specs: [
        %{dim_index: 0, initial: 0.1, prior_shape: 2.0, prior_scale: 1.0},
        %{dim_index: 1, initial: 0.1, prior_shape: 2.0, prior_scale: 1.0}
      ]
    }

    assert ModelSpec.validate!(spec) == spec
  end

  test "model specifications reject multivariate observation schedules" do
    schedule = ObservationSchedule.static(Nx.eye(2))

    spec = %ModelSpec{
      f: Nx.eye(2),
      h: schedule,
      x0: Nx.tensor([0.0, 0.0]),
      p0: Nx.eye(2),
      obs_var: 1.0,
      q_specs: [
        %{dim_index: 0, initial: 0.1, prior_shape: 2.0, prior_scale: 1.0},
        %{dim_index: 1, initial: 0.1, prior_shape: 2.0, prior_scale: 1.0}
      ]
    }

    assert_raise ArgumentError, ~r/model specification observation schedule must be scalar/, fn ->
      ModelSpec.validate!(spec)
    end
  end

  test "legacy model specifications retain static and time-varying meanings" do
    static = ObservationSchedule.from_model_spec(Nx.tensor([1.0, 0.0]), 3, 2)

    varying =
      ObservationSchedule.from_model_spec(
        Nx.tensor([[1.0, 0.0], [1.0, 0.5], [1.0, -0.5]]),
        3,
        2
      )

    assert Nx.to_flat_list(ObservationSchedule.tensor(static, 3)) ==
             [1.0, 0.0, 1.0, 0.0, 1.0, 0.0]

    assert Nx.to_flat_list(ObservationSchedule.tensor(varying, 3)) ==
             [1.0, 0.0, 1.0, 0.5, 1.0, -0.5]
  end

  test "compose concatenates static schedules along the state dimension" do
    level = ObservationSchedule.static(Nx.tensor([[1.0]]))
    trend = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))

    composed = ObservationSchedule.compose(level, trend)

    assert Nx.shape(ObservationSchedule.tensor(composed, 2)) == {2, 1, 3}
    assert Nx.to_flat_list(ObservationSchedule.tensor(composed, 1)) == [1.0, 1.0, 0.0]
  end

  test "compose broadcasts a static schedule across a time-varying schedule" do
    level = ObservationSchedule.static(Nx.tensor([[1.0]]))
    regression = ObservationSchedule.time_varying(Nx.tensor([[10.0], [20.0]]))

    composed = ObservationSchedule.compose(level, regression)

    assert Nx.shape(ObservationSchedule.tensor(composed, 2)) == {2, 1, 2}

    assert Nx.to_flat_list(ObservationSchedule.tensor(composed, 2)) ==
             [1.0, 10.0, 1.0, 20.0]
  end

  test "compose aligns two time-varying schedules step by step" do
    left = ObservationSchedule.time_varying(Nx.tensor([[1.0], [2.0]]))
    right = ObservationSchedule.time_varying(Nx.tensor([[10.0], [20.0]]))

    composed = ObservationSchedule.compose(left, right)

    assert Nx.to_flat_list(ObservationSchedule.tensor(composed, 2)) ==
             [1.0, 10.0, 2.0, 20.0]
  end

  test "compose rejects schedules with incompatible coverage or observation dimensions" do
    two_steps = ObservationSchedule.time_varying(Nx.tensor([[1.0], [2.0]]))
    three_steps = ObservationSchedule.time_varying(Nx.tensor([[1.0], [2.0], [3.0]]))

    assert_raise ArgumentError, ~r/same number of steps.*2 and 3/, fn ->
      ObservationSchedule.compose(two_steps, three_steps)
    end

    scalar = ObservationSchedule.static(Nx.tensor([[1.0]]))
    multivariate = ObservationSchedule.static(Nx.eye(2))

    assert_raise ArgumentError, ~r/same observation dimension.*1 and 2/, fn ->
      ObservationSchedule.compose(scalar, multivariate)
    end
  end

  test "repeat_last creates a finite future schedule without leaking list handling" do
    history = ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5]]))

    future = ObservationSchedule.repeat_last(history, 3)

    assert ObservationSchedule.kind(future) == :time_varying
    assert ObservationSchedule.steps(future) == 3
    assert Nx.to_flat_list(ObservationSchedule.tensor(future, 3)) == [0.5, 0.5, 0.5]

    static = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))
    assert ObservationSchedule.repeat_last(static, 3) == static
  end

  test "model specification adapter preserves legacy tensor and list forms" do
    static = ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))
    varying = ObservationSchedule.time_varying(Nx.tensor([[1.0], [0.5]]))

    assert %Nx.Tensor{} = ObservationSchedule.to_model_spec(static)
    assert Nx.shape(ObservationSchedule.to_model_spec(static)) == {1, 2}

    assert varying
           |> ObservationSchedule.to_model_spec()
           |> Enum.map(&Nx.to_flat_list/1) == [[1.0], [0.5]]
  end

  test "model composition accepts explicit schedules and preserves legacy output" do
    level = %{
      Components.local_level_spec()
      | h: ObservationSchedule.static(Nx.tensor([[1.0]]))
    }

    trend = %{
      Components.local_linear_trend_spec()
      | h: ObservationSchedule.static(Nx.tensor([[1.0, 0.0]]))
    }

    composed = Components.compose_specs(level, trend)

    assert %Nx.Tensor{} = composed.h
    assert Nx.shape(composed.h) == {1, 3}
    assert Nx.to_flat_list(composed.h) == [1.0, 1.0, 0.0]
  end

  test "structured Gibbs sampling consumes an explicit schedule" do
    schedule = ObservationSchedule.static(Nx.tensor([[1.0]]))

    spec = %ModelSpec{
      f: Nx.tensor([[1.0]]),
      h: schedule,
      x0: Nx.tensor([0.0]),
      p0: Nx.tensor([[1.0]]),
      obs_var: 0.5,
      q_specs: [%{dim_index: 0, initial: 0.1, prior_shape: 2.0, prior_scale: 1.0}]
    }

    [sample] =
      GibbsSampler.sample_structured([1.0, 1.2, 0.9], spec, 1,
        burn_in: 0,
        seed: 42,
        fused: false
      )

    assert length(sample.states) == 3
  end
end
