defmodule FireflyWeb.PageControllerTest do
  use FireflyWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ ~s(id="swarm")
    assert html =~ "You are a firefly"
  end
end
