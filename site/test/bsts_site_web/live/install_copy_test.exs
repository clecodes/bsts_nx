defmodule BstsSiteWeb.InstallCopyTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "the start page shows the Hex install for this release", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/start")

    requirement = BstsSite.library_requirement()
    assert requirement =~ ~r/^~> \d+\.\d+$/
    assert html =~ "{:bsts_nx, &quot;#{String.replace(requirement, ">", "&gt;")}&quot;}"
    refute html =~ "git:"
  end

  test "no page says the library is missing from Hex", %{conn: conn} do
    for path <- [~p"/start", ~p"/trust", ~p"/trust/honesty"] do
      {:ok, _view, html} = live(conn, path)

      assert html =~ BstsSite.library_version()
      refute html =~ ~r/not (yet )?(published )?on Hex/i
    end
  end
end
