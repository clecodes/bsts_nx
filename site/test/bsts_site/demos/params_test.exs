defmodule BstsSite.Demos.ParamsTest do
  use ExUnit.Case, async: true

  alias BstsSite.Demos.Params

  test "clamps integer and string slider values to the range" do
    range = 2..8

    assert Params.clamp_int(1, range) == 2
    assert Params.clamp_int(5, range) == 5
    assert Params.clamp_int("12", range) == 8
  end

  test "falls back to the first range value for invalid input" do
    assert Params.clamp_int("invalid", 2..8) == 2
    assert Params.clamp_int(nil, 2..8) == 2
  end

  test "clamps a float into [min, max]" do
    assert Params.clamp_float(0.02, 0.05, 0.5) == 0.05
    assert Params.clamp_float(0.2, 0.05, 0.5) == 0.2
    assert Params.clamp_float(1, 0.05, 0.5) == 0.5
  end
end
