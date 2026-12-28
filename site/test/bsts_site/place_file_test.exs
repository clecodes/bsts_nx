defmodule BstsSite.PlaceFileTest do
  use ExUnit.Case, async: true

  alias BstsSite.PlaceFile

  defp error(text) do
    assert {:error, message} = PlaceFile.parse(text)
    message
  end

  test "reads the columns in any order, with any common separator" do
    for text <- [
          "date,place,value\n2026-01-05,Store 1,4.5\n2026-01-06,Store 1,\n",
          "\uFEFFPlace;Value;Date\r\nStore 1;4.5;2026-01-05\r\nStore 1;;2026-01-06\r\n\r\n",
          "value\tdate\tplace\n4.5\t2026-01-05\t\"Store 1\"\n\t2026-01-06\tStore 1"
        ] do
      assert {:ok, file} = PlaceFile.parse(text)
      assert file.places == %{"Store 1" => %{~D[2026-01-05] => 4.5, ~D[2026-01-06] => nil}}
      assert {file.first, file.last} == {~D[2026-01-05], ~D[2026-01-06]}
    end
  end

  test "keeps commas inside quoted names" do
    assert {:ok, %{names: ["High St, 4"]}} =
             PlaceFile.parse("date,place,value\n2026-01-05,\"High St, 4\",1\n")
  end

  test "refuses instead of guessing, and names the row" do
    head = "date,place,value\n2026-01-05,A,1\n"
    assert error(head <> "03/04/2026,A,1\n") =~ ~r/Row 3: .*year-month-day/
    assert error(head <> "2026-01-05,A,2\n") =~ ~r/Row 3: .*already has a row/
    assert error(head <> "2026-01-06,A,\"1,250\"\n") =~ ~r/Row 3: .*plain number/
    assert error(head <> "2026-01-06,A,$5\n") =~ "plain number"
    assert error(head <> "2026-01-06,,5\n") =~ "place is missing"
    assert error(head <> "2026-01-06,A\n") =~ "2 columns instead of 3"
    assert error(head <> "2026-01-06,\"A,5\n") =~ "quotation mark"
    assert error("day,shop,sales\n2026-01-05,A,1\n") =~ "date, place and value"
    assert error("date,place,value\n") =~ "no numbers"
    assert error("  \n") =~ "empty"
    assert error(<<"date,place,value\n2026-01-05,Caf", 0xE9, ",1\n">>) =~ "CSV UTF-8"
  end

  test "refuses numbers too large to store" do
    for number <- ["1e999", String.duplicate("9", 400)] do
      assert error("date,place,value\n2026-01-05,A,#{number}\n") =~ "plain number"
    end
  end

  test "refuses a file of separators before unpacking it" do
    for mark <- ["\n", ",", ",\n"] do
      text = "date,place,value\n" <> String.duplicate(mark, 2_400_000) <> "x"
      {us, message} = :timer.tc(fn -> error(text) end)
      assert message =~ "too many rows"
      assert us < 2_000_000
    end
  end

  test "stops at the most places it can handle" do
    rows = for i <- 1..(PlaceFile.max_places() + 1), do: "2026-01-05,Store #{i},1\n"
    assert error(IO.iodata_to_binary(["date,place,value\n" | rows])) =~ "more than 30 places"
  end

  test "keeps the last two years, whatever the dates" do
    text = "date,place,value\n0001-01-01,A,1\n2024-01-01,A,1\n2026-01-05,A,1\n"
    assert {:ok, %{trimmed?: true} = file} = PlaceFile.parse(text)
    assert PlaceFile.days(file) == 731
    assert file.places == %{"A" => %{~D[2026-01-05] => 1.0}}
  end

  test "lists places in the order people count" do
    day = %{~D[2026-01-05] => 1}
    file = PlaceFile.new(%{"Store 10" => day, "Store 2" => day, "Annex" => day})
    assert file.names == ["Annex", "Store 2", "Store 10"]
  end

  test "finds closing days on the right weekday" do
    values = fn closed ->
      for i <- 0..400,
          day = Date.add(~D[2025-01-01], i),
          Date.day_of_week(day) not in closed,
          into: %{},
          do: {day, 5}
    end

    file = PlaceFile.new(%{"A" => values.([]), "B" => values.([7]), "C" => values.([1, 6])})

    assert PlaceFile.closed_weekdays(file) ==
             %{"A" => [], "B" => ["Sundays"], "C" => ["Mondays", "Saturdays"]}

    assert PlaceFile.recent_share(file, "C") == 1.0
  end

  test "inspecting a file shows no names or numbers" do
    {:ok, file} = PlaceFile.parse("date,place,value\n2026-01-05,Secret Shop,98765\n")
    refute inspect(file) =~ ~r/Secret|98765/
  end
end
