defmodule Firefly.SwarmConductor do
  @moduledoc """
  Global swarm state + beat scheduler.

  - Elects the first joining firefly as the "alpha" controller
  - Maintains shared tempo and swarm-wide musical parameters
  - Broadcasts beat events (with lookahead) to the cluster via Phoenix.PubSub
  """

  use GenServer

  alias Phoenix.PubSub
  alias FireflyWeb.Presence

  @name {:global, __MODULE__}

  @state_topic "swarm:state"
  @beat_topic "swarm:beat"

  defstruct [
    :alpha_id,
    :alpha_node,
    bpm: 96,
    running?: false,
    beat_index: 0,
    beat_timer_ref: nil,
    lookahead_ms: 150,
    # "time of night" energy (0..1) rises and falls slowly while running
    energy: 0.35,
    energy_cycle_beats: 96,
    # global ambience controls (alpha)
    global_filter_hz: 2200,
    global_reverb: 0.22,
    sync_strength: 0.65,
    scale: :pentatonic,
    key: :a
  ]

  @key_map %{
    "c" => :c,
    "c#" => :"c#",
    "d" => :d,
    "d#" => :"d#",
    "e" => :e,
    "f" => :f,
    "f#" => :"f#",
    "g" => :g,
    "g#" => :"g#",
    "a" => :a,
    "a#" => :"a#",
    "b" => :b
  }

  # --- Public API

  def start_link(_args) do
    GenServer.start_link(__MODULE__, %__MODULE__{}, name: @name)
  end

  def get_state() do
    GenServer.call(@name, :get_state)
  end

  def now_ms() do
    GenServer.call(@name, :now_ms)
  end

  def join(firefly_id) when is_binary(firefly_id) do
    GenServer.cast(@name, {:join, firefly_id})
  end

  def set_running(firefly_id, running?) when is_binary(firefly_id) and is_boolean(running?) do
    GenServer.cast(@name, {:set_running, firefly_id, running?})
  end

  def set_bpm(firefly_id, bpm) when is_binary(firefly_id) and is_integer(bpm) do
    GenServer.cast(@name, {:set_bpm, firefly_id, bpm})
  end

  def set_sync_strength(firefly_id, strength) when is_binary(firefly_id) and is_float(strength) do
    GenServer.cast(@name, {:set_sync_strength, firefly_id, strength})
  end

  def set_scale(firefly_id, scale) when is_binary(firefly_id) and is_atom(scale) do
    GenServer.cast(@name, {:set_scale, firefly_id, scale})
  end

  def set_key(firefly_id, key) when is_binary(firefly_id) and (is_atom(key) or is_binary(key)) do
    GenServer.cast(@name, {:set_key, firefly_id, key})
  end

  def set_global_effects(firefly_id, %{filter_hz: filter_hz, reverb: reverb})
      when is_binary(firefly_id) and is_integer(filter_hz) and is_float(reverb) do
    GenServer.cast(@name, {:set_global_effects, firefly_id, filter_hz, reverb})
  end

  # --- GenServer

  @impl true
  def init(state) do
    {:ok, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  def handle_call(:now_ms, _from, state) do
    {:reply, System.system_time(:millisecond), state}
  end

  @impl true
  def handle_cast({:join, firefly_id}, state) do
    state =
      cond do
        state.alpha_id == nil ->
          %{state | alpha_id: firefly_id, alpha_node: node()}

        alpha_present?(state.alpha_id) ->
          state

        # Alpha left or refreshed and got a new ID: re-elect on join
        true ->
          %{state | alpha_id: firefly_id, alpha_node: node()}
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_running, firefly_id, running?}, state) do
    state =
      if firefly_id == state.alpha_id do
        %{state | running?: running?}
      else
        state
      end

    state =
      if state.running? do
        schedule_next_beat(state)
      else
        cancel_beat_timer(state)
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_bpm, firefly_id, bpm}, state) do
    bpm = clamp(bpm, 40, 220)

    state =
      if firefly_id == state.alpha_id do
        %{state | bpm: bpm}
      else
        state
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_sync_strength, firefly_id, strength}, state) do
    state =
      if firefly_id == state.alpha_id do
        %{state | sync_strength: strength}
      else
        state
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_scale, firefly_id, scale}, state) do
    allowed = [:pentatonic, :major, :minor, :chromatic]

    state =
      cond do
        firefly_id != state.alpha_id ->
          state

        scale in allowed ->
          %{state | scale: scale}

        true ->
          state
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_key, firefly_id, key}, state) do
    key = parse_key(key)

    state =
      if firefly_id == state.alpha_id do
        %{state | key: key}
      else
        state
      end

    broadcast_state(state)
    {:noreply, state}
  end

  def handle_cast({:set_global_effects, firefly_id, filter_hz, reverb}, state) do
    state =
      if firefly_id == state.alpha_id do
        %{state | global_filter_hz: filter_hz, global_reverb: reverb}
      else
        state
      end

    broadcast_state(state)
    {:noreply, state}
  end

  @impl true
  def handle_info(:beat, %{running?: true} = state) do
    now_ms = System.system_time(:millisecond)

    # Keep alpha from getting "stuck" if the old alpha disappears mid-performance.
    state =
      if state.alpha_id && alpha_present?(state.alpha_id) do
        state
      else
        reelect_alpha(state)
      end

    state = update_energy(state)

    payload = %{
      beat: state.beat_index,
      bpm: state.bpm,
      at_ms: now_ms,
      play_at_ms: now_ms + state.lookahead_ms,
      lookahead_ms: state.lookahead_ms,
      energy: state.energy,
      global_filter_hz: state.global_filter_hz,
      global_reverb: state.global_reverb
    }

    PubSub.broadcast(Firefly.PubSub, @beat_topic, {:swarm_beat, payload})

    state
    |> bump_beat()
    |> clear_beat_timer_ref()
    |> schedule_next_beat()
    |> then(&{:noreply, &1})
  end

  def handle_info(:beat, state) do
    {:noreply, state}
  end

  # --- internals

  defp broadcast_state(state) do
    PubSub.broadcast(Firefly.PubSub, @state_topic, {:swarm_state, Map.from_struct(state)})
  end

  defp bump_beat(state), do: %{state | beat_index: state.beat_index + 1}

  defp schedule_next_beat(state) do
    state = cancel_beat_timer(state)
    interval_ms = trunc(60_000 / max(state.bpm, 1))
    ref = Process.send_after(self(), :beat, interval_ms)
    %{state | beat_timer_ref: ref}
  end

  defp cancel_beat_timer(%{beat_timer_ref: nil} = state), do: state

  defp cancel_beat_timer(%{beat_timer_ref: ref} = state) do
    _ = Process.cancel_timer(ref)
    %{state | beat_timer_ref: nil}
  end

  # When a beat fires, the stored ref is no longer useful (it already triggered).
  defp clear_beat_timer_ref(state), do: %{state | beat_timer_ref: nil}

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  defp update_energy(state) do
    # A slow sinusoid over `energy_cycle_beats` beats:
    # sunset (low) -> midnight (high) -> dawn (low)
    cycle = max(state.energy_cycle_beats, 8)
    t = rem(state.beat_index, cycle) / cycle
    energy = 0.5 + 0.5 * :math.sin(2.0 * :math.pi() * t - :math.pi() / 2.0)
    # Keep a baseline so it never fully dies
    %{state | energy: 0.2 + 0.8 * energy}
  end

  defp alpha_present?(alpha_id) when is_binary(alpha_id) do
    Presence.list("swarm:presence")
    |> Map.has_key?(alpha_id)
  end

  defp reelect_alpha(state) do
    ids = Presence.list("swarm:presence") |> Map.keys()

    case ids do
      [] ->
        %{state | alpha_id: nil, alpha_node: nil}

      [first | _] ->
        %{state | alpha_id: first, alpha_node: node()}
    end
  end

  defp parse_key(key) when is_atom(key) do
    # avoid guards with `in` on runtime lists
    if key in Map.values(@key_map), do: key, else: :a
  end

  defp parse_key(key) when is_binary(key) do
    key
    |> String.downcase()
    |> String.replace("♯", "#")
    |> then(fn k -> Map.get(@key_map, k, :a) end)
  end
end
