defmodule BstsSiteWeb.RoutesSmokeTest do
  use BstsSiteWeb.ConnCase, async: true

  test "GET / sends a Content-Security-Policy header restricting script-src", %{conn: conn} do
    conn = get(conn, ~p"/")

    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "script-src 'self'"
  end
end
