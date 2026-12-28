defmodule BstsSite.FormatTest do
  use ExUnit.Case, async: true

  alias BstsSite.Format

  describe "fmt/1,2" do
    test "defaults to 0 decimals" do
      assert Format.fmt(3) == "3"
      assert Format.fmt(3.4) == "3"
      assert Format.fmt(3.5) == "4"
      assert Format.fmt(-3.4) == "-3"
      assert Format.fmt(0) == "0"
      assert Format.fmt(0.0) == "0"
    end

    test "honors an explicit decimals arity, including on integers" do
      for {value, decimals, expected} <- [
            {3, 1, "3.0"},
            {3.14159, 2, "3.14"},
            {-3.14159, 2, "-3.14"},
            {0, 2, "0.00"},
            {12, 0, "12"}
          ] do
        assert Format.fmt(value, decimals) == expected
      end
    end

    test "falls back to to_string/1 for non-numbers" do
      assert Format.fmt(nil) == ""
      assert Format.fmt(:foo) == "foo"
      assert Format.fmt("already a string") == "already a string"
    end
  end

  describe "fmt1/1 and fmt2/1" do
    test "are fmt/2 with fixed decimals" do
      assert Format.fmt1(3.14159) == "3.1"
      assert Format.fmt1(-3.14159) == "-3.1"
      assert Format.fmt1(0) == "0.0"
      assert Format.fmt2(3.14159) == "3.14"
      assert Format.fmt2(-3.14159) == "-3.14"
      assert Format.fmt2(0) == "0.00"
    end
  end

  describe "signed/1,2 and signed1/1" do
    test "prefixes a sign, defaulting to 0 decimals" do
      assert Format.signed(5) == "+5"
      assert Format.signed(-5) == "-5"
      assert Format.signed(0) == "+0"
      assert Format.signed(0.0) == "+0"
    end

    test "honors an explicit decimals arity" do
      assert Format.signed(5.678, 1) == "+5.7"
      assert Format.signed(-5.678, 1) == "-5.7"
      assert Format.signed1(5.678) == "+5.7"
      assert Format.signed1(-5.678) == "-5.7"
    end
  end

  describe "pct/1,2 and pct_plain/1,2" do
    test "signed pct defaults to 1 decimal on the *100 value, zero reading as positive" do
      assert Format.pct(0.05) == "+5.0%"
      assert Format.pct(-0.05) == "-5.0%"
      assert Format.pct(0.0) == "+0.0%"
    end

    test "pct honors an explicit decimals arity" do
      assert Format.pct(0.12345, 2) == "+12.35%"
      assert Format.pct(-0.12345, 2) == "-12.35%"
    end

    test "pct falls back to to_string/1 for non-numbers" do
      assert Format.pct(nil) == ""
    end

    test "pct_plain has no sign prefix, same default decimals" do
      assert Format.pct_plain(0.05) == "5.0%"
      assert Format.pct_plain(-0.05) == "-5.0%"
      assert Format.pct_plain(0.12345, 2) == "12.35%"
    end
  end

  describe "day_and_time/2" do
    test "names the day and the hour" do
      days = ["Monday", "Tuesday"]

      assert Format.day_and_time(0, days) == "Monday at 12 am"
      assert Format.day_and_time(8, days) == "Monday at 8 am"
      assert Format.day_and_time(12, days) == "Monday at noon"
      assert Format.day_and_time(34, days) == "Tuesday at 10 am"
      assert Format.day_and_time(47, days) == "Tuesday at 11 pm"
    end
  end
end
