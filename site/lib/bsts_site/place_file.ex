defmodule BstsSite.PlaceFile do
  @moduledoc """
  Reads a visitor's CSV file of daily numbers into the shape
  `BstsNx.PlaceStudy` takes.

  Nothing is guessed. A date that could be read two ways, a number with a comma
  in it or a day listed twice is an error that names the line and says what to do.

  The visitor's names and numbers must not reach the logs, so inspecting this
  struct shows none of them.
  """

  alias BstsNx.PlaceStudy

  @derive {Inspect, only: [:id]}
  @enforce_keys [:id, :places, :names, :first, :last]
  defstruct [:id, :places, :names, :first, :last, trimmed?: false, not_positive: 0]

  @type t :: %__MODULE__{
          id: reference(),
          places: PlaceStudy.places(),
          names: [String.t()],
          first: Date.t(),
          last: Date.t(),
          trimmed?: boolean(),
          not_positive: non_neg_integer()
        }

  # `PlaceStudy.plan/2` slows down quickly with more places and more days, and
  # the server is small. Two years is well over the 455 days it needs.
  @max_places 30
  @max_days 731
  @max_name 60
  # Line ends and separators together: about 65,000 rows of three columns. Checked
  # before parsing, because a small file of bare separators unpacks to a huge one.
  @max_marks 200_000
  @max_number 30
  @columns ["date", "place", "value"]
  @weekdays ~w(Mondays Tuesdays Wednesdays Thursdays Fridays Saturdays Sundays)
  # The days PlaceStudy fits on, which decide which weekdays count as closed.
  @recent 182

  NimbleCSV.define(__MODULE__.Comma, separator: ",", escape: "\"")
  NimbleCSV.define(__MODULE__.Semicolon, separator: ";", escape: "\"")
  NimbleCSV.define(__MODULE__.Tab, separator: "\t", escape: "\"")

  def max_places, do: @max_places

  @doc "Wraps places that are already in shape, such as the example."
  @spec new(PlaceStudy.places()) :: t()
  def new(places) do
    days = for {_, values} <- places, {day, _} <- values, do: day
    {first, last} = Enum.min_max_by(days, &Date.to_gregorian_days/1)
    earliest = Date.add(last, 1 - @max_days)
    trimmed? = Date.before?(first, earliest)

    places =
      if trimmed?,
        do: Map.new(places, fn {name, values} -> {name, since(values, earliest)} end),
        else: places

    %__MODULE__{
      id: make_ref(),
      places: places,
      names: places |> Map.keys() |> Enum.sort_by(&natural/1),
      first: if(trimmed?, do: earliest, else: first),
      last: last,
      trimmed?: trimmed?,
      not_positive:
        Enum.sum_by(places, fn {_, values} -> Enum.count(values, fn {_, v} -> v && v <= 0 end) end)
    }
  end

  defp since(values, earliest),
    do: Map.reject(values, fn {day, _} -> Date.before?(day, earliest) end)

  # "Store 2" before "Store 10".
  defp natural(name) do
    ~r/\d+|\D+/u
    |> Regex.scan(name)
    |> Enum.map(fn [part] ->
      case Integer.parse(part) do
        {number, ""} -> {0, number, part}
        _ -> {1, 0, String.downcase(part)}
      end
    end)
  end

  @doc "Reads the text of a CSV file. The error is a sentence for the visitor."
  @spec parse(binary()) :: {:ok, t()} | {:error, String.t()}
  def parse(content) do
    content = String.replace_prefix(content, "\uFEFF", "")

    with :ok <- readable(content),
         {:ok, [header | rows]} <- rows(content),
         {:ok, order} <- columns(header),
         {:ok, places} <- places(rows, order) do
      {:ok, new(places)}
    end
  rescue
    # A crash report could quote the file.
    _ -> {:error, "We couldn't read this file. Check it against the example and try again."}
  end

  defp readable(content) do
    cond do
      not String.valid?(content) ->
        {:error,
         "We couldn't read the letters in this file. Save it again as \"CSV UTF-8\" and try once more."}

      String.trim(content) == "" ->
        {:error, "This file is empty. Choose another one."}

      marks(content) > @max_marks ->
        {:error,
         "This file has too many rows. Keep the last two years, with one row for each place and day."}

      true ->
        :ok
    end
  end

  defp marks(content) do
    for <<byte <- content>>, byte in [?\n, ?,, ?;, ?\t], reduce: 0 do
      count -> count + 1
    end
  end

  # The first line has two separators and three plain words, so it settles which
  # separator the file uses.
  defp rows(content) do
    [first | _] = String.split(content, ["\r\n", "\n"], parts: 2)

    parser =
      cond do
        String.contains?(first, ";") -> __MODULE__.Semicolon
        String.contains?(first, "\t") -> __MODULE__.Tab
        true -> __MODULE__.Comma
      end

    {:ok, parser.parse_string(content, skip_headers: false)}
  rescue
    # The parser's own message quotes the file.
    NimbleCSV.ParseError ->
      {:error,
       "A quotation mark in this file is never closed, so we can't tell the columns apart."}
  end

  defp columns(header) do
    names = Enum.map(header, &(&1 |> String.trim() |> String.downcase()))

    if Enum.sort(names) == @columns do
      {:ok, Enum.map(@columns, fn column -> Enum.find_index(names, &(&1 == column)) end)}
    else
      {:error,
       "The first line has to name three columns: date, place and value. Change the first line of your file and try again."}
    end
  end

  defp places(rows, order) do
    rows
    |> Enum.with_index(2)
    |> Enum.reject(fn {row, _} -> Enum.all?(row, &(String.trim(&1) == "")) end)
    |> Enum.reduce_while({:ok, %{}}, fn {row, line}, {:ok, places} ->
      with {:ok, name, day, value} <- row(row, order),
           {:ok, places} <- put(places, name, day, value) do
        {:cont, {:ok, places}}
      else
        {:error, message} -> {:halt, {:error, "Row #{line}: #{message}"}}
        {:stop, message} -> {:halt, {:error, message}}
      end
    end)
    |> case do
      {:ok, places} when places == %{} ->
        {:error, "This file has column names but no numbers under them."}

      other ->
        other
    end
  end

  defp row(row, order) when length(row) == 3 do
    [day, name, value] = Enum.map(order, &(row |> Enum.at(&1) |> String.trim()))

    with {:ok, name} <- name(name),
         {:ok, day} <- day(day),
         {:ok, value} <- value(value),
         do: {:ok, name, day, value}
  end

  defp row(row, _order),
    do: {:error, "this row has #{length(row)} columns instead of 3."}

  defp name(""), do: {:error, "the place is missing."}

  defp name(name) do
    if String.length(name) <= @max_name,
      do: {:ok, name},
      else: {:error, "the name of the place is longer than #{@max_name} letters."}
  end

  defp day(text) do
    case Date.from_iso8601(text) do
      {:ok, day} ->
        {:ok, day}

      {:error, _} ->
        {:error,
         "we can't be sure which day this is. Write dates as year-month-day, like 2026-04-03."}
    end
  end

  defp value(""), do: {:ok, nil}

  defp value(text) do
    # Float.parse raises on a number with hundreds of digits.
    case byte_size(text) <= @max_number && Float.parse(text) do
      {number, ""} ->
        {:ok, number}

      _ ->
        {:error,
         "the value isn't a plain number. Write 1250.5, with no commas, spaces or currency signs."}
    end
  end

  defp put(places, name, day, value) do
    case places do
      %{^name => %{^day => _}} ->
        {:error,
         "this place already has a row for this day. Keep one row for each place and day."}

      %{^name => values} ->
        {:ok, %{places | name => Map.put(values, day, value)}}

      _ when map_size(places) == @max_places ->
        {:stop,
         "This file has more than #{@max_places} places, which is the most this page can handle. Keep the ones most like the places you would change."}

      _ ->
        {:ok, Map.put(places, name, %{day => value})}
    end
  end

  @doc "How many days the file covers, first to last."
  def days(%__MODULE__{first: first, last: last}), do: Date.diff(last, first) + 1

  @doc "Days between the first and last date with no usable number, over all places."
  def missing(%__MODULE__{} = file) do
    length(file.names) * days(file) -
      Enum.sum_by(file.places, fn {_, values} ->
        Enum.count(values, fn {_, value} -> value && value > 0 end)
      end)
  end

  @doc """
  The weekdays each place is normally closed, by PlaceStudy's own rule:
  `%{"Store 1" => ["Sundays"], ...}`, with an empty list for a place open all week.
  """
  def closed_weekdays(%__MODULE__{} = file) do
    Map.new(file.places, fn {name, values} ->
      open = values |> recent(file.last) |> PlaceStudy.open_weekdays()
      closed = Enum.map(Enum.to_list(0..6) -- open, &weekday(file.last, &1))
      {name, Enum.filter(@weekdays, &(&1 in closed))}
    end)
  end

  @doc "The share of the last half year's open days on which a place has a number."
  def recent_share(%__MODULE__{} = file, name) do
    values = recent(file.places[name], file.last)
    open = PlaceStudy.open_weekdays(values)

    seen =
      values
      |> Enum.with_index()
      |> Enum.count(fn {value, day} -> value && rem(day, 7) in open end)

    seen / (div(@recent, 7) * length(open))
  end

  defp recent(values, last) do
    for back <- (@recent - 1)..0//-1 do
      value = values[Date.add(last, -back)]
      if value && value > 0, do: value
    end
  end

  defp weekday(last, index) do
    Enum.at(@weekdays, Date.day_of_week(Date.add(last, index + 1 - @recent)) - 1)
  end
end
