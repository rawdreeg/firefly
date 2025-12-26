defmodule Firefly.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      FireflyWeb.Telemetry,
      {Cluster.Supervisor,
       [Application.get_env(:libcluster, :topologies, []), [name: Firefly.ClusterSupervisor]]},
      {Phoenix.PubSub, name: Firefly.PubSub},
      FireflyWeb.Presence,
      Firefly.SwarmConductor,
      Firefly.Swarm.VoiceSupervisor,
      Firefly.Swarm.SyncManager,
      # Start a worker by calling: Firefly.Worker.start_link(arg)
      # {Firefly.Worker, arg},
      # Start to serve requests, typically the last entry
      FireflyWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Firefly.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    FireflyWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
