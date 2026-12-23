defmodule BstsSite.Demos.Params do
  @moduledoc """
  Shared param-clamping helpers for the demo modules.

  `clamp_int/2` covers the byte-identical 3-clause integer clamp that used
  to be copy-pasted per module. `clamp_float/3` covers the float variant
  (`Range.t()` can't hold floats, hence the separate `min`/`max` arity) —
  route a page's float clamp *core* through it even when the page keeps its
  own wrapper for extra behavior (rounding, defaults, etc).
  """

  @doc "Clamps an integer (or a binary/other value coerced to one) into `range`."
  @spec clamp_int(integer() | binary() | term(), Range.t()) :: integer()
  def clamp_int(value, range) when is_integer(value) do
    value
    |> max(range.first)
    |> min(range.last)
  end

  def clamp_int(value, range) when is_binary(value) do
    case Integer.parse(value) do
      {integer, _rest} -> clamp_int(integer, range)
      :error -> range.first
    end
  end

  def clamp_int(_value, range), do: range.first

  @doc "Clamps a number into `[min, max]`, coercing to float."
  @spec clamp_float(number(), number(), number()) :: float()
  def clamp_float(value, min, max) when is_number(value) do
    value
    |> Kernel.max(min)
    |> Kernel.min(max)
    |> Kernel.*(1.0)
  end
end
