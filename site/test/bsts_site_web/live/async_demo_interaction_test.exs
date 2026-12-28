defmodule BstsSiteWeb.AsyncDemoInteractionTest do
  use BstsSiteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "marketing opens by running its default analysis and renders the posterior", %{
    conn: conn
  } do
    {:ok, view, _html} = live(conn, ~p"/demos/marketing")

    # The connected mount starts the default fit itself (or serves it from the
    # default cache), so there is nothing to click.
    render_async(view, 30_000)

    assert has_element?(view, "#marketing-mcmc")
    assert has_element?(view, "#marketing-posterior")
  end

  test "the place study can be re-run after a slider change", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/demos/places")
    render_async(view, 30_000)
    assert has_element?(view, "#places-estimate")

    view
    |> form("#places-controls")
    |> render_change(%{"effect" => "-30", "changed" => "4", "noise" => "4"})

    refute has_element?(view, "#places-estimate")

    view |> element("#places-run") |> render_click()
    render_async(view, 30_000)

    assert has_element?(view, ".verdict-card", "Sales fell by about")
  end

  test "marketing analysis can be re-run from the button after a slider change", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/demos/marketing")
    render_async(view, 30_000)

    view |> form("#marketing-controls") |> render_change(%{"lift" => "30", "noise" => "10"})
    refute has_element?(view, "#marketing-mcmc")

    view |> element("button[phx-click=run_mcmc]") |> render_click()
    render_async(view, 30_000)

    assert has_element?(view, "#marketing-mcmc")
  end
end
