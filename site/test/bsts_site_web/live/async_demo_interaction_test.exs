defmodule BstsSiteWeb.AsyncDemoInteractionTest do
  use BstsSiteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "marketing analysis starts after mount and renders its posterior", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/demos/marketing")

    view
    |> element("button[phx-click=run_mcmc]")
    |> render_click()

    render_async(view, 30_000)

    assert has_element?(view, "#marketing-mcmc")
    assert has_element?(view, "#marketing-posterior")
  end
end
