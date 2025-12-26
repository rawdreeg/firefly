defmodule Firefly.SwarmConductorStarter do
  @moduledoc false

  def child_spec(_arg) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [[]]},
      type: :worker,
      restart: :permanent,
      shutdown: 500
    }
  end

  def start_link(_args) do
    case Firefly.SwarmConductor.start_link([]) do
      {:error, {:already_started, _pid}} -> :ignore
      other -> other
    end
  end
end
