defmodule BstsNx.UtilsValidatePositiveIntegerTest do
  use ExUnit.Case, async: true

  alias BstsNx.Utils

  test "accepts positive integers" do
    assert Utils.validate_positive_integer!("n", 1) == :ok
    assert Utils.validate_positive_integer!("n", 1000) == :ok
  end

  test "rejects zero, negatives, and non-integers with a field-specific message" do
    assert_raise ArgumentError, "n_pre must be a positive integer, got: 0", fn ->
      Utils.validate_positive_integer!("n_pre", 0)
    end

    assert_raise ArgumentError, ~r/^thin must be a positive integer, got: -3$/, fn ->
      Utils.validate_positive_integer!("thin", -3)
    end

    assert_raise ArgumentError, ~r/must be a positive integer/, fn ->
      Utils.validate_positive_integer!("num_samples", 2.5)
    end
  end
end
