defmodule FireflyWeb.PageController do
  use FireflyWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
