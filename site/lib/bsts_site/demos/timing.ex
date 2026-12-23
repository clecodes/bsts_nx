defmodule BstsSite.Demos.Timing do
  @moduledoc """
  One elapsed-ms convention for the "computed live in N ms" honesty badge.

  Ceils a microsecond duration up to the millisecond actually spent
  (`max(div(max(us, 0) + 999, 1000), 1)`), floored at 1 ms so a
  sub-millisecond fit never reads as "0 ms". This used to be five different
  formulas (ceil-div, floor via `System.convert_time_unit/3`, 1- and
  2-decimal `Float.round/2`, monotonic-ms subtraction) feeding the same
  badge at different precisions; now every demo shares this one.
  """

  @doc "Converts a microsecond duration into the badge's integer-ms convention."
  @spec elapsed_ms(integer()) :: pos_integer()
  def elapsed_ms(microseconds) when is_integer(microseconds) do
    max(div(max(microseconds, 0) + 999, 1000), 1)
  end
end
