defmodule BstsSiteWeb.ClientIpTest do
  use BstsSiteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  defp client_id(conn) do
    {:ok, view, _html} = live(conn, ~p"/start")
    :sys.get_state(view.pid).socket.assigns.client_id
  end

  test "visitors behind the Fly proxy get their own limiter identity", %{conn: conn} do
    for ip <- ["203.0.113.7", "2001:db8::1"] do
      assert conn |> put_req_header("fly-client-ip", ip) |> client_id() == ip
    end
  end

  test "falls back to the peer address without the proxy header", %{conn: conn} do
    assert client_id(conn) == "127.0.0.1"
  end
end
