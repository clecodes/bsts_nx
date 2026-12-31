defmodule BstsSiteWeb.RoutesSmokeTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias BstsSite.Demos.DefaultCache
  alias BstsSiteWeb.Demos.DemandLive

  test "GET / sends a Content-Security-Policy header restricting script-src", %{conn: conn} do
    conn = get(conn, ~p"/")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "script-src 'self'"
  end

  # Every parameterless `live` route from router.ex, with an element only that
  # page renders: a chart or form id where it has one, otherwise its heading.
  @routes [
    {"/", "#hero-chart"},
    {"/check", "#check-upload"},
    {"/demos", "h1", "Seven questions it can answer"},
    {"/demos/places", "#places-series"},
    {"/demos/marketing", "#marketing-fast"},
    {"/demos/tv", "#tv-windows"},
    {"/demos/audience", "#audience-games"},
    {"/demos/demand", "#demand-fan"},
    {"/demos/anomaly", "#anomaly-stream"},
    {"/demos/policy", "#policy-series"},
    {"/engine", "h1", "The method in six steps"},
    {"/engine/noise", "button[phx-click=regenerate]"},
    {"/engine/kalman", "#kalman-chart"},
    {"/engine/smoother", "#smoother-chart"},
    {"/engine/gibbs", "#gibbs-data"},
    {"/engine/compose", "#compose-f"},
    {"/engine/counterfactual", "#counterfactual-adjust-form"},
    {"/trust", "a[href=\"/trust/calibration\"]"},
    {"/trust/calibration", "#calibration-data"},
    {"/trust/diagnostics", "#diagnostics-fit"},
    {"/trust/honesty", "h3", "About the charts on this site"},
    {"/speed", "#speed-scenario"},
    {"/start", "h1"}
  ]

  for route <- @routes do
    [path, selector | text] = Tuple.to_list(route)

    test "mounts #{path}", %{conn: conn} do
      {:ok, view, _html} = live(conn, unquote(path))
      assert has_element?(view, unquote_splicing([selector | text]))
    end
  end

  # One instant-lane (non-MCMC) interaction per page, through the rendered
  # control, checking that the figure it drives changed. Buttons that sample
  # (`run`, `run_mcmc`, `race`, `fit`, `run_sweep`, `run_checks`) are not
  # clicked here.
  describe "instant-lane events" do
    for {path, form, params, target} <- [
          {"/", "#hub-controls", %{"lift" => "10", "noise" => "5"}, "#hero-chart"},
          {"/demos/marketing", "#marketing-controls", %{"lift" => "30", "noise" => "12"},
           "#marketing-fast"},
          {"/demos/places", "#places-controls",
           %{"effect" => "-20", "changed" => "3", "noise" => "12"}, "#places-series"},
          {"/demos/audience", "#audience-controls",
           %{"team" => "Moles", "start" => "afternoon", "luck" => "10"}, "#audience-games"},
          {"/demos/tv", "#tv-adjust-form", %{"strength" => "18"}, "#tv-attribution"},
          {"/demos/policy", "#policy-controls", %{"reduction" => "-20", "noise" => "10"},
           "#policy-series"},
          {"/engine/kalman", "#kalman-tune-form", %{"q_idx" => "0", "r_idx" => "0"},
           "#kalman-chart"},
          {"/engine/counterfactual", "#counterfactual-adjust-form", %{"effect" => "15"},
           "#counterfactual-adjust-form"}
        ] do
      test "changing the controls on #{path} redraws its figure", %{conn: conn} do
        {:ok, view, _html} = live(conn, unquote(path))
        before = view |> element(unquote(target)) |> render()

        view |> form(unquote(form), unquote(Macro.escape(params))) |> render_change()

        refute view |> element(unquote(target)) |> render() == before
      end
    end

    test "audience reveals the real answer, and hides it for another game", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demos/audience")
      assert_reveals_truth(view)

      view |> form("#audience-controls", %{"team" => "Owls"}) |> render_change()
      refute has_element?(view, ".redacted.revealed")
    end

    test "noise quiz deals a new batch", %{conn: conn} do
      {:ok, view, before} = live(conn, ~p"/engine/noise")
      refute view |> element("button[phx-click=regenerate]") |> render_click() == before
    end

    test "smoother draws one trajectory", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/engine/smoother")
      before = view |> element("#smoother-chart") |> render()
      view |> element("#smoother-draw") |> render_click()
      refute view |> element("#smoother-chart") |> render() == before
    end

    test "compose rebuilds the transition matrix", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/engine/compose")
      chip = "button[phx-value-group=seasonal][phx-value-choice=\"4\"]"
      before = view |> element("#compose-f") |> render()

      view |> element(chip) |> render_click()

      assert has_element?(view, chip <> "[aria-pressed=true]")
      refute view |> element("#compose-f") |> render() == before
    end

    test "planting an anomaly changes the stream", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demos/anomaly")
      before = view |> element("#anomaly-stream") |> render()

      view |> form("#anomaly-controls", %{"hour" => "3", "magnitude" => "45"}) |> render_change()
      view |> element("button[phx-click=add_anomaly]") |> render_click()

      refute view |> element("#anomaly-stream") |> render() == before
    end
  end

  # These controls appear once the page has its default fit, so prime the cache
  # the way boot warm-up does. The page then opens with the result drawn.
  describe "controls that need a default fit" do
    test "demand service level re-prices the order", %{conn: conn} do
      DefaultCache.get(:demand_fit, &DemandLive.default_fit/0)
      {:ok, view, _html} = live(conn, ~p"/demos/demand")

      view |> form("#service-form", %{"service_level" => "90"}) |> render_change()

      assert has_element?(view, "#service-form", "90% sure")
      assert has_element?(view, ".verdict-card", "to be 90% sure")
    end

    for {path, key, page} <- [
          {"/demos/places", :place_study, BstsSiteWeb.Demos.PlaceStudyLive},
          {"/engine/gibbs", :gibbs_run, BstsSiteWeb.Engine.GibbsLive},
          {"/trust/calibration", :calibration_sweep, BstsSiteWeb.Trust.CalibrationLive},
          {"/trust/diagnostics", :diagnostics_result, BstsSiteWeb.Trust.DiagnosticsLive}
        ] do
      test "#{path} reveals the planted truth", %{conn: conn} do
        DefaultCache.get(unquote(key), &unquote(page).default_fit/0)
        {:ok, view, _html} = live(conn, unquote(path))
        assert_reveals_truth(view)
      end
    end
  end

  # The race is never cached, so this test has to run it. Its own client address
  # keeps it clear of the per-visitor cap that other async tests share.
  test "speed reveals the planted truth after a race", %{conn: conn} do
    {:ok, view, _html} =
      conn |> put_req_header("fly-client-ip", "203.0.113.20") |> live(~p"/speed")

    view |> element("#race-button") |> render_click()
    render_async(view, 60_000)

    assert has_element?(view, "#race-answers")
    assert_reveals_truth(view)
  end

  defp assert_reveals_truth(view) do
    refute has_element?(view, ".redacted.revealed")
    view |> element("button[phx-click=reveal_truth]") |> render_click()
    assert has_element?(view, ".redacted.revealed")
    refute has_element?(view, "button[phx-click=reveal_truth]")
  end
end
