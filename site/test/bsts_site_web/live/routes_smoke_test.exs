defmodule BstsSiteWeb.RoutesSmokeTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "GET / sends a Content-Security-Policy header restricting script-src", %{conn: conn} do
    conn = get(conn, ~p"/")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "script-src 'self'"
  end

  # Every parameterless `live` route from router.ex's `scope "/"` block.
  @routes [
    "/",
    "/demos",
    "/demos/marketing",
    "/demos/tv",
    "/demos/demand",
    "/demos/anomaly",
    "/demos/policy",
    "/engine",
    "/engine/noise",
    "/engine/kalman",
    "/engine/smoother",
    "/engine/gibbs",
    "/engine/compose",
    "/engine/counterfactual",
    "/trust",
    "/trust/calibration",
    "/trust/diagnostics",
    "/trust/honesty",
    "/speed",
    "/start"
  ]

  for route <- @routes do
    test "mounts #{route}" do
      conn = Phoenix.ConnTest.build_conn()
      {:ok, _view, html} = live(conn, unquote(route))
      assert html =~ "<svg" or html =~ "BstsNx"
    end
  end

  # One instant-lane (non-MCMC) event per interactive page, exercising the
  # library shapes each handler feeds back into the template. Event names
  # and param keys are copied verbatim from each LiveView's `handle_event`
  # heads. MCMC-triggering events (`run`, `run_mcmc`, `race`, `fit`,
  # `run_sweep`, `run_checks`) are deliberately not fired here.
  describe "instant-lane events" do
    test "hub adjust re-renders the counterfactual without refitting via MCMC" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/")
      html = render_change(view, "adjust", %{"lift" => "10", "noise" => "5"})
      assert html =~ "<svg"
    end

    test "marketing adjust re-renders the fast lane" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/demos/marketing")
      html = render_change(view, "adjust", %{"lift" => "30", "noise" => "12"})
      assert html =~ "<svg"
    end

    test "tv adjust re-runs the fast-lane attribution" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/demos/tv")

      html =
        render_change(view, "adjust", %{
          "start_a" => "5",
          "start_b" => "15",
          "start_c" => "20",
          "strength" => "18"
        })

      assert html =~ "<svg"
    end

    test "demand service re-prices the order quantity without refitting" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/demos/demand")
      html = render_change(view, "service", %{"service_level" => "90"})
      assert html =~ "<svg"
    end

    test "anomaly adjust replants and rescores inline" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/demos/anomaly")

      html =
        render_change(view, "adjust", %{"hour" => "10", "magnitude" => "25", "alpha" => "0.05"})

      assert html =~ "<svg"
    end

    test "policy adjust rebuilds the scenario" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/demos/policy")
      html = render_change(view, "adjust", %{"reduction" => "-20", "noise" => "10"})
      assert html =~ "<svg"
    end

    test "noise quiz regenerate deals a fresh deterministic batch" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/noise")
      html = render_click(view, "regenerate")
      assert html =~ "<svg"
    end

    test "kalman tune re-runs the eager filter" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/kalman")
      html = render_change(view, "tune", %{"q_idx" => "3", "r_idx" => "5"})
      assert html =~ "<svg"
    end

    test "smoother draw pulls one Carter-Kohn trajectory" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/smoother")
      html = render_click(view, "draw")
      assert html =~ "<svg"
    end

    test "gibbs reveal_truth flips the answer key without sampling" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/gibbs")
      html = render_click(view, "reveal_truth")
      assert html =~ "<svg"
    end

    test "compose configure rebuilds the transition matrix live" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/compose")
      html = render_click(view, "configure", %{"group" => "seasonal", "choice" => "4"})
      assert html =~ "<svg"
    end

    test "counterfactual adjust rebuilds the scenario without fitting" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/engine/counterfactual")
      html = render_change(view, "adjust", %{"effect" => "15"})
      assert html =~ "<svg"
    end

    test "calibration reveal_truth flips the answer key without sweeping" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/trust/calibration")
      html = render_click(view, "reveal_truth")
      assert html =~ "<svg"
    end

    test "diagnostics reveal_truth flips the answer key without refitting" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/trust/diagnostics")
      html = render_click(view, "reveal_truth")
      assert html =~ "<svg"
    end

    test "speed reveal_truth flips the answer key without racing" do
      {:ok, view, _html} = live(Phoenix.ConnTest.build_conn(), ~p"/speed")
      html = render_click(view, "reveal_truth")
      assert html =~ "<svg"
    end
  end
end
