defmodule Firefly.Swarm.SyncManager do
  @moduledoc """
  Maintains recent blink phases and provides a circular mean phase.

  This is a simple, Kuramoto-inspired building block:
  each voice can query the mean phase of recently active fireflies and
  gently adjust toward it.
  """

  use GenServer

  alias Phoenix.PubSub

  @state_topic "swarm:state"
  @notes_topic "swarm:notes"

  @name __MODULE__

  def start_link(_args) do
    GenServer.start_link(__MODULE__, %{}, name: @name)
  end

  def mean_phase(excluding_id \\ nil) do
    case GenServer.whereis(@name) do
      nil ->
        nil

      _pid ->
        try do
          GenServer.call(@name, {:mean_phase, excluding_id})
        catch
          :exit, _ ->
            # If the SyncManager is restarting, treat as "no neighbors yet".
            nil
        end
    end
  end

  @impl true
  def init(_args) do
    PubSub.subscribe(Firefly.PubSub, @state_topic)
    PubSub.subscribe(Firefly.PubSub, @notes_topic)

    {:ok, %{bpm: 96, phases: %{}, last_seen_ms: %{}}}
  end

  @impl true
  def handle_info({:swarm_state, %{bpm: bpm}}, state) when is_integer(bpm) do
    {:noreply, %{state | bpm: bpm}}
  end

  def handle_info({:swarm_state, _}, state), do: {:noreply, state}

  def handle_info({:swarm_note, %{firefly_id: id, timestamp: ts_ms}}, state)
      when is_binary(id) and is_integer(ts_ms) do
    period = period_ms(state.bpm)
    phase = 2.0 * :math.pi() * frac(rem(ts_ms, period), period)

    state =
      state
      |> put_in([:phases, id], phase)
      |> put_in([:last_seen_ms, id], ts_ms)

    {:noreply, state}
  end

  def handle_info({:swarm_note, _}, state), do: {:noreply, state}

  @impl true
  def handle_call({:mean_phase, excluding_id}, _from, state) do
    now_ms = System.system_time(:millisecond)

    # Only consider fairly recent events (keeps "neighbors" local in time)
    cutoff_ms = now_ms - 3_000

    phases =
      state.phases
      |> Enum.reject(fn {id, _} ->
        id == excluding_id or Map.get(state.last_seen_ms, id, 0) < cutoff_ms
      end)
      |> Enum.map(fn {_id, phase} -> phase end)

    reply =
      case phases do
        [] ->
          nil

        list ->
          circular_mean(list)
      end

    {:reply, reply, state}
  end

  defp circular_mean(phases) do
    {sx, sy} =
      Enum.reduce(phases, {0.0, 0.0}, fn theta, {sx, sy} ->
        {sx + :math.cos(theta), sy + :math.sin(theta)}
      end)

    :math.atan2(sy, sx)
  end

  defp frac(_a, b) when b == 0, do: 0.0
  defp frac(a, b), do: a / b

  defp period_ms(bpm) when bpm <= 0, do: 1
  defp period_ms(bpm), do: trunc(60_000 / bpm)
end
