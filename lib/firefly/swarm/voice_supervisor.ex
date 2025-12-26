defmodule Firefly.Swarm.VoiceSupervisor do
  @moduledoc false

  use DynamicSupervisor

  alias Firefly.Swarm.Voice

  @name __MODULE__

  def start_link(_args) do
    DynamicSupervisor.start_link(__MODULE__, :ok, name: @name)
  end

  @impl true
  def init(:ok) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  def start_voice(opts) when is_list(opts) do
    spec = {Voice, opts}
    DynamicSupervisor.start_child(@name, spec)
  end
end
