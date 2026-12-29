defmodule BstsSite.Demos.PlanCheck do
  @moduledoc """
  The logic behind `/check`: could this data show whether a change worked?

  Runs `BstsNx.PlaceStudy.plan/2` on the example stores or on a visitor's file.
  The study is assumed to start the day after the last day in the data.
  """

  alias BstsNx.PlaceStudy
  alias BstsSite.Demos.PlaceStudy, as: Example
  alias BstsSite.Demos.Timing
  alias BstsSite.PlaceFile

  @weeks [2, 4, 8]
  @history 455
  # Comparison places needed on top of one for each changed place.
  @spare 3
  # PlaceStudy leaves out a comparison place with less than this share of days.
  @enough 0.9

  @doc "The example: the 12 made-up stores of `/demos/places`, before their change."
  def example do
    0
    |> Example.scenario(Example.defaults().changed, Example.defaults().noise)
    |> Map.fetch!(:places)
    |> Map.new(fn {name, values} ->
      {name, Map.filter(values, fn {day, _} -> Date.before?(day, Example.change_date()) end)}
    end)
    |> PlaceFile.new()
  end

  @doc "The places the example starts with ticked."
  def example_changed(%PlaceFile{names: names}), do: Enum.take(names, 3)

  def default_fit do
    file = example()
    # The id changes on every call. The page matches the default by this mark.
    %{run(file, example_changed(file)) | id: :example}
  end

  @doc "The most places that can change and still leave enough to compare with."
  def most_changed(%PlaceFile{names: names}), do: max(div(length(names) - @spare, 2), 0)

  @doc "The fewest places a file can have."
  def fewest_places, do: @spare + 2

  @doc """
  The plan, or why there is none. Never raises: an exception here would put the
  visitor's numbers in the logs.
  """
  def run(%PlaceFile{} = file, changed) do
    {us, answer} = :timer.tc(fn -> answer(file, changed) end)

    Map.merge(
      %{
        id: file.id,
        changed: changed,
        execution: %{method_used: "PlaceStudy.plan", elapsed_ms: Timing.elapsed_ms(us)}
      },
      answer
    )
  end

  defp answer(file, changed) do
    plan =
      PlaceStudy.plan(file.places,
        changed: changed,
        change_date: Date.add(file.last, 1),
        weeks: @weeks
      )

    case Enum.filter(plan, & &1.detectable_rise) do
      [] -> %{rows: [], problem: problem(file, changed)}
      rows -> %{rows: rows, problem: nil}
    end
  rescue
    _ -> %{rows: [], problem: problem(file, changed)}
  end

  # Why PlaceStudy had no answer, starting with what the visitor can fix.
  defp problem(file, changed) do
    needed = @history - PlaceFile.days(file)
    sparse = Enum.filter(changed, &(PlaceFile.recent_share(file, &1) < @enough))
    unusable = unusable(file, changed)

    cond do
      needed > 0 ->
        {"There isn't enough history yet.",
         "You have #{PlaceFile.days(file)} days and this needs #{@history}. Add older numbers, or come back in #{needed} days."}

      sparse != [] ->
        {"Too many days are missing.",
         "#{list(sparse)} #{if match?([_], sparse), do: "has", else: "have"} gaps in the last six months. A place needs a number for at least 9 in every 10 days it is open, and has to be open at least five days a week."}

      length(file.names) - length(changed) - length(unusable) < length(changed) + @spare ->
        {"There aren't enough places to compare with.",
         "#{list(unusable)} can't be used, because they are closed on days when the places you ticked are open, or have too many gaps. Add places that are open on the same days."}

      true ->
        {"This data has too many gaps.",
         "We test the method on every earlier week, and too few of those weeks have enough numbers. Fill in missing days, or add older numbers."}
    end
  end

  @doc """
  Comparison places that can't be used, because they have too few numbers on the
  days the changed places are open.
  """
  def unusable(file, changed) do
    closed = PlaceFile.closed_weekdays(file)

    Enum.filter(file.names -- changed, fn name ->
      Enum.any?(changed, &(closed[name] -- closed[&1] != [])) or
        PlaceFile.recent_share(file, name) < @enough
    end)
  end

  @doc "Names in a sentence, shortened when there are many."
  def list([one]), do: one
  def list(names) when length(names) > 4, do: "#{length(names)} places"
  def list(names), do: "#{names |> Enum.drop(-1) |> Enum.join(", ")} and #{List.last(names)}"

  @doc """
  Whether a study could show the change the visitor expects: `size` percent, up
  or down. Gives the shortest study that could, or the best that any can do.
  """
  def advice(rows, direction, size) do
    found = Enum.find(rows, &(100 * detectable(&1, direction) <= size))

    if found,
      do: {:yes, found.weeks},
      else: {:no, rows |> Enum.map(&detectable(&1, direction)) |> Enum.min()}
  end

  def detectable(row, :rise), do: row.detectable_rise
  def detectable(row, :fall), do: row.detectable_fall

  @doc "The code this page runs, shown in the under-the-hood panel."
  def code_snippet do
    ~S"""
    # places: %{"Store 1" => %{~D[2025-01-06] => 214, ...}, "Store 2" => ...}
    BstsNx.PlaceStudy.plan(places,
      changed: ["Store 1", "Store 2", "Store 3"],
      change_date: ~D[2026-07-06],
      weeks: [2, 4, 8]
    )
    #=> [%{weeks: 2, detectable_rise: ..., detectable_fall: ..., ...}, ...]
    """
  end
end
