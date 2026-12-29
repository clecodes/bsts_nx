defmodule BstsSiteWeb.CheckLiveTest do
  use BstsSiteWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BstsSite.Demos.{DefaultCache, PlanCheck}

  # Its own client address keeps this file clear of the per-visitor cap that
  # other tests share.
  setup %{conn: conn} do
    DefaultCache.get(:plan_check, &BstsSiteWeb.CheckLive.default_fit/0)

    {:ok, view, _html} =
      conn |> put_req_header("fly-client-ip", "203.0.113.30") |> live(~p"/check")

    %{view: view}
  end

  # The example stores as a CSV file, with the names changed.
  defp csv(opts \\ []) do
    closed = Keyword.get(opts, :closed, [])
    days = Keyword.get(opts, :days, 500)
    places = Keyword.get(opts, :places, 8)
    example = PlanCheck.example()
    from = Date.add(example.last, 1 - days)

    rows =
      for name <- Enum.take(example.names, places),
          {day, value} <- example.places[name],
          not Date.before?(day, from),
          Date.day_of_week(day) not in closed,
          do: "#{day},Quiet #{name},#{value}\n"

    IO.iodata_to_binary(["date,place,value\n" | rows])
  end

  defp upload(view, content, name \\ "sales.csv") do
    view
    |> file_input("#check-upload", :file, [%{name: name, content: content, type: "text/csv"}])
    |> render_upload(name)
  end

  defp run(view, positions) do
    view |> form("#check-places") |> render_change(%{"changed" => positions})
    view |> form("#check-places") |> render_submit()
    render_async(view, 60_000)
  end

  test "opens with the example already answered", %{view: view} do
    assert has_element?(view, "#check-plan")
    assert has_element?(view, "#check-advice", "as planned")
  end

  test "the advice follows the change the visitor expects", %{view: view} do
    view |> form("#check-expect", %{"direction" => "fall", "size" => "60"}) |> render_change()
    assert has_element?(view, "#check-advice", "This study could work")
    assert has_element?(view, "#check-advice", "60% fall")
  end

  test "answers for an uploaded file, and goes back to the example", %{view: view} do
    upload(view, csv())
    assert has_element?(view, "#check-summary", "8 places")
    refute has_element?(view, "#check-result")
    assert has_element?(view, "#check-run[disabled]")

    run(view, ["0", "1"])
    assert has_element?(view, "#check-plan")

    view |> element("#check-example") |> render_click()
    assert has_element?(view, "#check-summary", "12 places")
  end

  test "answers for places closed on Sundays", %{view: view} do
    upload(view, csv(closed: [7]))
    assert has_element?(view, "#check-summary", "Closed on Sundays: every place")
    run(view, ["0"])
    assert has_element?(view, "#check-plan")
  end

  test "says what to do when there is no answer", %{view: view} do
    upload(view, csv(days: 300))
    run(view, ["0"])
    assert has_element?(view, "#check-problem", "come back in 155 days")

    upload(view, csv(closed: [5, 6, 7]))
    run(view, ["0"])
    assert has_element?(view, "#check-problem", "at least five days a week")

    upload(view, csv(places: 4))
    assert has_element?(view, "#check-too-few", "at least 5 places")
    refute has_element?(view, "#check-run")
  end

  test "a file it cannot use leaves the page as it was", %{view: view} do
    upload(view, "date,place,value\n03/04/2026,A,1\n")
    assert has_element?(view, "#check-upload-error", "Row 2")
    assert has_element?(view, "#check-plan")
  end

  test "never ticks more places than can be compared", %{view: view} do
    upload(view, csv())
    names = ["x", "99" | Enum.map(0..7, &to_string/1)]
    render_change(element(view, "#check-places"), %{"changed" => names})

    assert view
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("#check-places input[checked]")
           |> Enum.count() == 2
  end

  test "keeps the file off the disk and out of the logs", %{view: view} do
    log =
      capture_log([level: :info], fn ->
        upload(view, csv())
        run(view, ["0"])
        Process.flag(:trap_exit, true)
        # A crash report prints the state of the page.
        ref = Process.monitor(view.pid)
        GenServer.stop(view.pid, :test_crash)
        assert_receive {:DOWN, ^ref, _, _, :test_crash}
      end)

    assert log =~ "test_crash"
    refute log =~ "Quiet"
  end
end
