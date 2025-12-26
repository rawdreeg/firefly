defmodule FireflyWeb.SwarmLive do
  @moduledoc """
  Main Firefly swarm UI.

  - Joins the swarm (Presence)
  - Starts a per-device FireflyVoice
  - Subscribes to beat + note events
  """

  use Phoenix.LiveView, layout: {FireflyWeb.Layouts, :app}

  import FireflyWeb.CoreComponents

  alias Firefly.Swarm.VoiceSupervisor
  alias Firefly.SwarmConductor
  alias Phoenix.PubSub

  @presence_topic "swarm:presence"
  @state_topic "swarm:state"
  @beat_topic "swarm:beat"
  @notes_topic "swarm:notes"

  @colors ["#ffb86c", "#f1fa8c", "#50fa7b", "#ffd6a5", "#ffe66d"]
  @roles [:melody, :harmony, :bass, :percussion, :ambient]
  @scales [:pentatonic, :major, :minor, :chromatic]
  @keys [:c, :"c#", :d, :"d#", :e, :f, :"f#", :g, :"g#", :a, :"a#", :b]

  @impl true
  def mount(_params, _session, socket) do
    id = random_id()
    role = :melody
    color = Enum.random(@colors)
    swarm_state = SwarmConductor.get_state() |> Map.from_struct()

    form_data = %{
      "role" => Atom.to_string(role),
      "blink_density" => "0.55",
      "bpm" => to_string(Map.get(swarm_state, :bpm, 96)),
      "sync_strength" => to_string(Map.get(swarm_state, :sync_strength, 0.65)),
      "scale" => Atom.to_string(Map.get(swarm_state, :scale, :pentatonic)),
      "key" => Atom.to_string(Map.get(swarm_state, :key, :a)),
      "global_filter_hz" => to_string(Map.get(swarm_state, :global_filter_hz, 2200)),
      "global_reverb" => to_string(Map.get(swarm_state, :global_reverb, 0.22))
    }

    socket =
      socket
      |> assign(:firefly_id, id)
      |> assign(:role, role)
      |> assign(:color, color)
      |> assign(:roles, @roles)
      |> assign(:scales, @scales)
      |> assign(:keys, @keys)
      |> assign(:blink_density, 0.55)
      |> assign(:voice_pid, nil)
      |> assign(:swarm_state, swarm_state)
      |> assign(:variant, :swarm)
      |> assign(:form_data, form_data)
      |> assign(:fireflies, %{})
      |> assign(:fireflies_json, "[]")

    if connected?(socket) do
      PubSub.subscribe(Firefly.PubSub, @presence_topic)
      PubSub.subscribe(Firefly.PubSub, @state_topic)
      PubSub.subscribe(Firefly.PubSub, @beat_topic)
      PubSub.subscribe(Firefly.PubSub, @notes_topic)

      {:ok, _} =
        FireflyWeb.Presence.track(self(), @presence_topic, id, %{
          role: role,
          color: color,
          online_at: System.system_time(:second),
          node: Atom.to_string(node())
        })

      send(self(), :after_join)
    end

    {:ok, socket}
  end

  @impl true
  def handle_info(:after_join, socket) do
    Firefly.SwarmConductor.join(socket.assigns.firefly_id)

    {:ok, pid} =
      VoiceSupervisor.start_voice(
        id: socket.assigns.firefly_id,
        role: socket.assigns.role,
        color: socket.assigns.color
      )

    fireflies = FireflyWeb.Presence.list(@presence_topic)
    swarm_state = SwarmConductor.get_state() |> Map.from_struct()

    {:noreply,
     socket
     |> assign(:voice_pid, pid)
     |> assign(:fireflies, fireflies)
     |> assign(:fireflies_json, encode_fireflies_json(fireflies))
     |> assign(:swarm_state, swarm_state)
     |> assign(:form_data, sync_form_data_with_state(socket.assigns.form_data, swarm_state))}
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    fireflies = FireflyWeb.Presence.list(@presence_topic)

    {:noreply,
     socket
     |> assign(:fireflies, fireflies)
     |> assign(:fireflies_json, encode_fireflies_json(fireflies))}
  end

  def handle_info({:swarm_state, state}, socket) do
    {:noreply,
     socket
     |> assign(:swarm_state, state)
     |> assign(:form_data, sync_form_data_with_state(socket.assigns.form_data, state))}
  end

  def handle_info({:swarm_beat, payload}, socket) do
    {:noreply, push_event(socket, "swarm:beat", payload)}
  end

  def handle_info({:swarm_note, event}, socket) do
    {:noreply, push_event(socket, "swarm:note", event)}
  end

  @impl true
  def handle_event("blink", _params, socket) do
    if is_pid(socket.assigns.voice_pid) do
      Firefly.Swarm.Voice.blink(socket.assigns.voice_pid)
    end

    {:noreply, socket}
  end

  def handle_event("controls_change", params, socket) when is_map(params) do
    socket =
      socket
      |> assign(:form_data, Map.merge(socket.assigns.form_data, params))
      |> maybe_set_role(params)
      |> maybe_set_density(params)
      |> maybe_set_alpha_controls(params)

    {:noreply, socket}
  end

  def handle_event("toggle_run", _params, socket) do
    state = socket.assigns.swarm_state || %{}
    running? = Map.get(state, :running?, false)
    SwarmConductor.set_running(socket.assigns.firefly_id, !running?)
    {:noreply, socket}
  end

  def handle_event("time_sync", %{"client_sent_ms" => client_sent_ms}, socket) do
    # Use the conductor node's clock (alpha time authority).
    {:reply, %{server_ms: SwarmConductor.now_ms(), client_sent_ms: client_sent_ms}, socket}
  end

  defp random_id() do
    6
    |> :crypto.strong_rand_bytes()
    |> Base.encode32(padding: false)
    |> binary_part(0, 8)
    |> String.downcase()
  end

  defp parse_role(role_str, roles, default) when is_list(roles) do
    case Enum.find(roles, fn r -> Atom.to_string(r) == role_str end) do
      nil -> default
      role -> role
    end
  end

  defp parse_atom_choice(str, allowed, default) when is_list(allowed) do
    case Enum.find(allowed, fn a -> Atom.to_string(a) == str end) do
      nil -> default
      atom -> atom
    end
  end

  defp sync_form_data_with_state(form_data, swarm_state) do
    form_data
    |> Map.put("bpm", to_string(Map.get(swarm_state, :bpm, 96)))
    |> Map.put("sync_strength", to_string(Map.get(swarm_state, :sync_strength, 0.65)))
    |> Map.put("scale", Atom.to_string(Map.get(swarm_state, :scale, :pentatonic)))
    |> Map.put("key", Atom.to_string(Map.get(swarm_state, :key, :a)))
    |> Map.put("global_filter_hz", to_string(Map.get(swarm_state, :global_filter_hz, 2200)))
    |> Map.put("global_reverb", to_string(Map.get(swarm_state, :global_reverb, 0.22)))
  end

  defp maybe_set_role(socket, %{"role" => role_str}) do
    role = parse_role(role_str, socket.assigns.roles, socket.assigns.role)

    if is_pid(socket.assigns.voice_pid) do
      Firefly.Swarm.Voice.set_role(socket.assigns.voice_pid, role)
    end

    FireflyWeb.Presence.update(self(), @presence_topic, socket.assigns.firefly_id, fn meta ->
      Map.put(meta, :role, role)
    end)

    assign(socket, :role, role)
  end

  defp maybe_set_role(socket, _), do: socket

  defp maybe_set_density(socket, %{"blink_density" => density}) do
    d = density |> parse_float(0.55) |> clamp(0.0, 1.0)

    if is_pid(socket.assigns.voice_pid) do
      Firefly.Swarm.Voice.set_density(socket.assigns.voice_pid, d)
    end

    assign(socket, :blink_density, d)
  end

  defp maybe_set_density(socket, _), do: socket

  defp maybe_set_alpha_controls(socket, params) do
    alpha_id = socket.assigns.swarm_state && socket.assigns.swarm_state[:alpha_id]

    if socket.assigns.firefly_id == alpha_id do
      _ = maybe_set_bpm(socket, params)
      _ = maybe_set_sync_strength(socket, params)
      _ = maybe_set_scale(socket, params)
      _ = maybe_set_key(socket, params)
      _ = maybe_set_global_effects(socket, params)
      socket
    else
      socket
    end
  end

  defp maybe_set_bpm(socket, %{"bpm" => bpm}) do
    bpm = bpm |> parse_int(96) |> clamp(40, 220)
    SwarmConductor.set_bpm(socket.assigns.firefly_id, bpm)
  end

  defp maybe_set_bpm(_socket, _), do: :ok

  defp maybe_set_sync_strength(socket, %{"sync_strength" => strength}) do
    strength = strength |> parse_float(0.65) |> clamp(0.0, 1.0)
    SwarmConductor.set_sync_strength(socket.assigns.firefly_id, strength)
  end

  defp maybe_set_sync_strength(_socket, _), do: :ok

  defp maybe_set_scale(socket, %{"scale" => scale}) do
    scale = parse_atom_choice(scale, socket.assigns.scales, :pentatonic)
    SwarmConductor.set_scale(socket.assigns.firefly_id, scale)
  end

  defp maybe_set_scale(_socket, _), do: :ok

  defp maybe_set_key(socket, %{"key" => key}) do
    key = parse_atom_choice(key, socket.assigns.keys, :a)
    SwarmConductor.set_key(socket.assigns.firefly_id, key)
  end

  defp maybe_set_key(_socket, _), do: :ok

  defp maybe_set_global_effects(socket, %{"global_filter_hz" => hz, "global_reverb" => reverb}) do
    filter_hz = hz |> parse_int(2200) |> clamp(250, 8_000)
    reverb = reverb |> parse_float(0.22) |> clamp(0.0, 0.6)

    SwarmConductor.set_global_effects(socket.assigns.firefly_id, %{
      filter_hz: filter_hz,
      reverb: reverb
    })
  end

  defp maybe_set_global_effects(_socket, _), do: :ok

  defp parse_int(v, _default) when is_integer(v), do: v

  defp parse_int(v, default) when is_binary(v) do
    case Integer.parse(v) do
      {i, _} -> i
      :error -> default
    end
  end

  defp parse_int(_v, default), do: default

  defp parse_float(v, _default) when is_float(v), do: v
  defp parse_float(v, _default) when is_integer(v), do: v * 1.0

  defp parse_float(v, default) when is_binary(v) do
    case Float.parse(v) do
      {f, _} -> f
      :error -> default
    end
  end

  defp parse_float(_v, default), do: default

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)

  defp encode_fireflies_json(fireflies) do
    fireflies_payload =
      fireflies
      |> Enum.flat_map(fn {id, %{metas: metas}} ->
        Enum.map(metas, fn meta ->
          %{
            id: id,
            role: meta[:role] || "melody",
            color: meta[:color] || "#ffb86c"
          }
        end)
      end)

    Phoenix.json_library().encode!(fireflies_payload)
  end
end
