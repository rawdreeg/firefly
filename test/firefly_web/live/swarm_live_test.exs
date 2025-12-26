defmodule FireflyWeb.SwarmLiveTest do
  use FireflyWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "renders the swarm UI", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#swarm")
    assert has_element?(view, "#swarm-toggle")
    assert has_element?(view, "#swarm-canvas")
  end
end
