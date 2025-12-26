defmodule Firefly.Swarm.Voice do
  @moduledoc """
  One GenServer per connected device ("firefly") that decides when/what to play.

  - Decides probabilistically when to "blink" on each beat
  - Adapts density as the swarm grows
  - Synchronizes timing via a coupling rule (phase locking + rhythm snapping)
  - Broadcasts note events to the swarm via Phoenix.PubSub
  """

  use GenServer

  alias Firefly.Music
  alias Firefly.Swarm.SyncManager
  alias Phoenix.PubSub

  @beat_topic "swarm:beat"
  @state_topic "swarm:state"
  @notes_topic "swarm:notes"

  defstruct [
    :id,
    :role,
    :color,
    scale: :pentatonic,
    key: :a,
    blink_density: 0.55,
    range: {52, 88},
    sync_strength: 0.65,
    phase: 0.0,
    drift: 0.0,
    last_heard_pitch: nil,
    last_heard_at_ms: nil
  ]

  # --- API

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  def blink(pid_or_name) do
    GenServer.cast(pid_or_name, :blink)
  end

  def set_role(pid_or_name, role) do
    GenServer.cast(pid_or_name, {:set_role, role})
  end

  def set_density(pid_or_name, density) do
    GenServer.cast(pid_or_name, {:set_density, density})
  end

  # --- GenServer

  @impl true
  def init(opts) do
    id = Keyword.fetch!(opts, :id)
    role = Keyword.get(opts, :role, :melody)
    color = Keyword.get(opts, :color, "#ffb86c")

    state = %__MODULE__{
      id: id,
      role: role,
      color: color,
      # tiny individuality; helps emergence
      drift: (:rand.uniform() - 0.5) * 0.10,
      phase: (:rand.uniform() - 0.5) * :math.pi()
    }

    PubSub.subscribe(Firefly.PubSub, @beat_topic)
    PubSub.subscribe(Firefly.PubSub, @notes_topic)
    PubSub.subscribe(Firefly.PubSub, @state_topic)

    {:ok, state}
  end

  @impl true
  def handle_cast(:blink, state) do
    {:noreply, emit_note(state, System.system_time(:millisecond), 0.6)}
  end

  def handle_cast({:set_role, role}, state) do
    {:noreply, %{state | role: role}}
  end

  def handle_cast({:set_density, density}, state) do
    d = density |> to_float() |> clampf(0.0, 1.0)
    {:noreply, %{state | blink_density: d}}
  end

  @impl true
  def handle_info({:swarm_beat, %{play_at_ms: play_at_ms} = beat}, state) do
    n = max(firefly_count(), 1)
    # density adaptation: more fireflies => sparser patterns
    base_p = state.blink_density / :math.sqrt(n)
    energy = beat_energy(beat)

    # energy raises activity gently, but never explodes
    p =
      base_p *
        case state.role do
          :ambient -> 0.65 + 0.55 * energy
          :percussion -> 0.55 + 0.35 * energy
          _ -> 0.55 + 0.45 * energy
        end

    period_ms = period_ms_from_bpm()
    mean = SyncManager.mean_phase(state.id)

    # Kuramoto-ish coupling toward the mean phase of recent blinks
    phase =
      case mean do
        nil ->
          normalize_phase(state.phase + state.drift)

        mean_theta ->
          # slightly stronger coupling when energy rises
          k = state.sync_strength * (0.55 + 0.45 * energy)
          normalize_phase(state.phase + state.drift + k * :math.sin(mean_theta - state.phase))
      end

    # schedule within the beat based on phase (phase 0 aligns to beat)
    offset_ms =
      phase
      |> phase_to_offset_ms(period_ms)
      |> rhythm_lock(period_ms, state.sync_strength)

    target_ms = play_at_ms + offset_ms

    state = %{state | phase: phase}

    if :rand.uniform() < p do
      {:noreply, emit_note(state, target_ms, energy)}
    else
      {:noreply, state}
    end
  end

  def handle_info({:swarm_beat, _}, state), do: {:noreply, state}

  def handle_info({:swarm_state, %{scale: scale, key: key, sync_strength: strength}}, state) do
    {:noreply, %{state | scale: scale, key: key, sync_strength: strength}}
  end

  def handle_info({:swarm_state, _}, state), do: {:noreply, state}

  # Hear other notes (for primitive call/response / harmony choices)
  def handle_info({:swarm_note, %{firefly_id: other_id, pitch: pitch, timestamp: at_ms}}, state)
      when other_id != state.id do
    {:noreply, %{state | last_heard_pitch: pitch, last_heard_at_ms: at_ms}}
  end

  def handle_info({:swarm_note, _}, state), do: {:noreply, state}

  # --- internals

  defp emit_note(state, at_ms, energy) do
    {pitch_hz, kind, waveform} = pick_pitch(state, energy)

    event = %{
      firefly_id: state.id,
      role: state.role,
      color: state.color,
      pitch: pitch_hz,
      kind: kind,
      waveform: waveform,
      duration: pick_duration(state.role, energy),
      velocity: pick_velocity(state.role, energy),
      timestamp: at_ms
    }

    PubSub.broadcast(Firefly.PubSub, @notes_topic, {:swarm_note, event})
    state
  end

  defp pick_pitch(%{role: :percussion} = _state, _energy) do
    {0.0, :noise, :noise}
  end

  defp pick_pitch(state, energy) do
    midi =
      case {state.role, state.last_heard_pitch, state.last_heard_at_ms} do
        {:harmony, pitch_hz, at_ms} when is_number(pitch_hz) and is_integer(at_ms) ->
          # If we heard something recently, respond with a simple 3rd/5th above/below.
          if System.system_time(:millisecond) - at_ms < 2_000 do
            heard_midi = hz_to_midi(pitch_hz)
            heard_midi + Enum.random([3, 4, 7, -5])
          else
            Music.random_midi_in_scale(state.scale, state.key, state.range)
          end

        {:bass, _, _} ->
          # Keep bass lower
          {lo, _hi} = state.range
          Music.random_midi_in_scale(state.scale, state.key, {lo - 12, lo + 8})

        _ ->
          Music.random_midi_in_scale(state.scale, state.key, state.range)
      end

    {Music.midi_to_hz(midi), :tone, pick_waveform(state.role, energy)}
  end

  defp pick_waveform(role, energy) do
    case role do
      :ambient -> if energy > 0.62, do: :fm, else: :sine
      :bass -> :triangle
      :harmony -> if energy > 0.72, do: :fm, else: :sine
      :melody -> :triangle
      _ -> :sine
    end
  end

  defp pick_duration(role, energy) do
    case role do
      :percussion -> 0.08
      :bass -> 0.22 + 0.10 * energy
      :ambient -> 0.55 + 0.55 * energy
      _ -> 0.14 + 0.16 * energy
    end
  end

  defp pick_velocity(role, energy) do
    case role do
      :percussion -> 0.65 + 0.25 * energy
      :bass -> 0.52 + 0.22 * energy
      :ambient -> 0.22 + 0.25 * energy
      _ -> 0.40 + 0.28 * energy
    end
  end

  defp hz_to_midi(hz) when is_number(hz) and hz > 0 do
    trunc(69 + 12 * (:math.log(hz / 440.0) / :math.log(2.0)))
  end

  defp firefly_count() do
    FireflyWeb.Presence.list("swarm:presence")
    |> map_size()
  end

  defp period_ms_from_bpm() do
    try do
      state = Firefly.SwarmConductor.get_state()
      trunc(60_000 / max(state.bpm, 1))
    catch
      _, _ -> 625
    end
  end

  defp beat_energy(%{energy: e}) when is_number(e), do: e
  defp beat_energy(_), do: 0.5

  defp phase_to_offset_ms(phase, period_ms) do
    trunc(phase / (2.0 * :math.pi()) * period_ms)
  end

  # Rhythm locking: snap toward quarter subdivisions as sync_strength increases.
  defp rhythm_lock(offset_ms, period_ms, sync_strength) do
    snap_weight = clampf(sync_strength, 0.0, 1.0) * 0.65

    snaps = [0.0, 0.25, 0.5, 0.75]
    raw = offset_ms * 1.0

    nearest =
      snaps
      |> Enum.map(fn f -> f * period_ms end)
      |> Enum.min_by(fn candidate -> abs(candidate - raw) end)

    trunc(raw * (1.0 - snap_weight) + nearest * snap_weight)
  end

  defp normalize_phase(theta) do
    two_pi = 2.0 * :math.pi()
    t = :math.fmod(theta, two_pi)
    if t < 0, do: t + two_pi, else: t
  end

  defp to_float(v) when is_float(v), do: v
  defp to_float(v) when is_integer(v), do: v * 1.0

  defp to_float(v) when is_binary(v) do
    case Float.parse(v) do
      {f, _} -> f
      :error -> 0.0
    end
  end

  defp clampf(v, lo, hi), do: v |> max(lo) |> min(hi)
end
