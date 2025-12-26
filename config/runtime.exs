import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/firefly start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if config_env() != :test and System.get_env("PHX_SERVER") do
  config :firefly, FireflyWeb.Endpoint, server: true
end

if config_env() != :test do
  config :firefly, FireflyWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end

defmodule Firefly.RuntimeEnv do
  @moduledoc false

  def bool_env(var, default \\ false) do
    case System.get_env(var) do
      nil -> default
      "" -> default
      "1" -> true
      "true" -> true
      "TRUE" -> true
      "yes" -> true
      "YES" -> true
      "0" -> false
      "false" -> false
      "FALSE" -> false
      "no" -> false
      "NO" -> false
      _ -> default
    end
  end
end

#
# Distributed swarm networking (libcluster)
#
# Each device/node should set:
# - `FIREFLY_NODE_NAME`: e.g. "firefly@192.168.1.23" (must be reachable by other devices)
# - `FIREFLY_COOKIE`: shared secret cookie for all nodes in the swarm (same on all devices)
#
# Note: We'll default to a non-distributed local node if FIREFLY_NODE_NAME is not set.
#
node_name = System.get_env("FIREFLY_NODE_NAME")
cookie = System.get_env("FIREFLY_COOKIE")

if node_name && node_name != "" do
  {:ok, _} = Node.start(String.to_atom(node_name))

  if cookie && cookie != "" do
    Node.set_cookie(String.to_atom(cookie))
  end
end

config :libcluster,
  topologies: [
    firefly_gossip: [
      strategy: Cluster.Strategy.Gossip,
      config: [
        # Default gossip port is 45892
        port: String.to_integer(System.get_env("FIREFLY_GOSSIP_PORT", "45892")),
        # Bind UDP listener to all interfaces by default
        if_addr: System.get_env("FIREFLY_GOSSIP_IF_ADDR", "0.0.0.0"),
        # Default multicast address from libcluster docs
        multicast_addr: System.get_env("FIREFLY_GOSSIP_MULTICAST_ADDR", "233.252.1.32"),
        multicast_ttl: String.to_integer(System.get_env("FIREFLY_GOSSIP_TTL", "1")),
        # Optional encryption secret for gossip packets (recommended if you’re on a shared network)
        secret: System.get_env("FIREFLY_GOSSIP_SECRET"),
        # Some networks block multicast; enable broadcast-only mode if needed
        broadcast_only: Firefly.RuntimeEnv.bool_env("FIREFLY_GOSSIP_BROADCAST_ONLY", false)
      ]
    ]
  ]

if config_env() == :prod do
  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :firefly, FireflyWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :firefly, FireflyWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :firefly, FireflyWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :firefly, Firefly.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end
