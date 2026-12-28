defmodule BstsSite.Format do
  @moduledoc """
  Shared number-formatting helpers for the site's demo pages.

  These collect the one-line `:erlang.float_to_binary/2` wrappers that used
  to be copy-pasted as private functions across a dozen LiveViews. `import`
  this module and call the bare names; the `decimals` arity lets a page
  override the default precision without re-deriving the formula.

  `fmt1/1`, `fmt2/1`, and `signed1/1` are convenience aliases for the
  one-decimal and two-decimal calls that appear at many call sites — they
  are definitions, not duplicates, since every page shares this one copy.
  """

  @doc "Formats a number with `decimals` digits (default 0). Non-numbers fall back to `to_string/1`."
  @spec fmt(term(), non_neg_integer()) :: binary()
  def fmt(value, decimals \\ 0)

  def fmt(value, decimals) when is_number(value),
    do: :erlang.float_to_binary(value * 1.0, decimals: decimals)

  def fmt(value, _decimals), do: to_string(value)

  @doc "`fmt(value, 1)`."
  @spec fmt1(term()) :: binary()
  def fmt1(value), do: fmt(value, 1)

  @doc "`fmt(value, 2)`."
  @spec fmt2(term()) :: binary()
  def fmt2(value), do: fmt(value, 2)

  @doc "Formats a number with an explicit `+`/`-` sign and `decimals` digits (default 0)."
  @spec signed(number(), non_neg_integer()) :: binary()
  def signed(value, decimals \\ 0)

  def signed(value, decimals) when is_number(value) do
    prefix = if value >= 0, do: "+", else: ""
    prefix <> :erlang.float_to_binary(value * 1.0, decimals: decimals)
  end

  @doc "`signed(value, 1)`."
  @spec signed1(number()) :: binary()
  def signed1(value), do: signed(value, 1)

  @doc """
  Formats a fraction as a signed percentage (`value * 100`) with `decimals`
  digits (default 1). Non-numbers fall back to `to_string/1`.
  """
  @spec pct(term(), non_neg_integer()) :: binary()
  def pct(value, decimals \\ 1)

  def pct(value, decimals) when is_number(value) do
    prefix = if value >= 0, do: "+", else: ""
    prefix <> :erlang.float_to_binary(value * 100.0, decimals: decimals) <> "%"
  end

  def pct(value, _decimals), do: to_string(value)

  @doc """
  An hour counted from midnight at the start of the first day in `days`, as a
  day and a time: `day_and_time(34, ["Monday", "Tuesday"])` is
  `"Tuesday at 10 am"`.
  """
  @spec day_and_time(non_neg_integer(), [String.t()]) :: String.t()
  def day_and_time(hour, days), do: "#{Enum.at(days, div(hour, 24))} at #{clock(rem(hour, 24))}"

  defp clock(0), do: "12 am"
  defp clock(12), do: "noon"
  defp clock(hour) when hour < 12, do: "#{hour} am"
  defp clock(hour), do: "#{hour - 12} pm"

  @doc "Formats a fraction as an unsigned percentage (`value * 100`) with `decimals` digits (default 1)."
  @spec pct_plain(number(), non_neg_integer()) :: binary()
  def pct_plain(value, decimals \\ 1)

  def pct_plain(value, decimals) when is_number(value),
    do: :erlang.float_to_binary(value * 100.0, decimals: decimals) <> "%"
end
