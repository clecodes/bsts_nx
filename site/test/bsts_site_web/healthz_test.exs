defmodule BstsSiteWeb.HealthzTest do
  use BstsSiteWeb.ConnCase, async: true

  test "GET /healthz answers 200 without touching the router", %{conn: conn} do
    conn = get(conn, "/healthz")
    assert response(conn, 200) == "ok"
    assert conn.halted
  end
end
