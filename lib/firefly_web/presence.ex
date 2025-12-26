defmodule FireflyWeb.Presence do
  @moduledoc """
  Tracks connected "fireflies" across the cluster.

  Presence data is replicated across connected Erlang nodes via Phoenix.PubSub.
  """

  use Phoenix.Presence,
    otp_app: :firefly,
    pubsub_server: Firefly.PubSub
end
