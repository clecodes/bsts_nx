defmodule BstsNx.ImputerPrototypeTest do
  use ExUnit.Case, async: true

  alias BstsNx.Imputer

  test "imputes an interior gap on a linear ramp near the true value" do
    # True series is the ramp 1..7; index 3 (value 4.0) is missing.
    obs = [1.0, 2.0, 3.0, nil, 5.0, 6.0, 7.0]
    rows = Imputer.impute(obs, f: 1.0, h: 1.0, q: 1.0, r: 0.25)

    gap = Enum.find(rows, & &1.missing?)
    assert gap.index == 3
    assert gap.missing?
    # Smoothed estimate should land near the true 4.0 and carry finite uncertainty.
    assert_in_delta gap.imputed, 4.0, 1.0
    assert gap.std > 0.0 and gap.std == gap.std
  end

  test "leaves observed points finite and returns one row per input" do
    obs = [10.0, nil, 12.0, 13.0]
    rows = Imputer.impute(obs)
    assert length(rows) == length(obs)
    assert Enum.all?(rows, fn r -> is_float(r.imputed) and r.imputed == r.imputed end)
  end
end
