# Firefly

**Firefly** is a browser-based, distributed musical instrument built with **Phoenix LiveView** and **Distributed Elixir**.

Open it on a few phones/computers on the same network and each device becomes a glowing “firefly” in a musical swarm:
notes are **blinks** (light + sound) that gradually form synchronized, emergent patterns.

## What’s included

- **Phoenix LiveView UI** at `/` (dark night theme)
- **Distributed node discovery** via `libcluster` **Gossip** strategy (multicast UDP)
- **Presence-based swarm membership** (count + roles + colors)
- **Server-side musical engine**
  - `Firefly.SwarmConductor`: global BPM + start/stop + beat broadcast
  - `Firefly.Swarm.Voice`: one GenServer per connected device that decides when/what to play
  - Density adaptation + call-and-response + phase syncing + rhythm locking
- **Client-side synthesis** with **Web Audio API**
  - Local oscillators + noise percussion + FM shimmer
  - ADSR “blink” envelope
  - Ambience chain: lowpass + delay + reverb (with alpha-controlled global ambience)
- **Canvas swarm visualization**: particles drift + pulse on notes + subtle tempo wash

Musical rule notes live in `docs/musical_rules.md`.

## Quick start (Docker, recommended if you don’t have Elixir installed)

From the project root:

```bash
docker compose up
```

Then visit `http://localhost:4000` in your browser.

### Testing the swarm quickly

- Open **multiple tabs**: each tab becomes a new firefly.
- The **first** firefly becomes the **alpha** and can press **“Let the Fireflies Play”** to start the beat.
- **Tap/click anywhere** to “blink” manually (also unlocks audio on most browsers).

## LAN clustering (multiple devices on the same Wi‑Fi)

Firefly uses `libcluster` **Gossip** (multicast UDP) and Distributed Erlang cookies.

### Required environment variables (set on every device)

- **`FIREFLY_NODE_NAME`**: a reachable distributed node name, e.g. `firefly@192.168.1.23`
- **`FIREFLY_COOKIE`**: shared cookie value across all devices in the swarm

Optional:

- **`FIREFLY_GOSSIP_SECRET`**: encrypt gossip packets (recommended on shared networks)
- **`FIREFLY_GOSSIP_BROADCAST_ONLY=true`**: use broadcast if multicast is blocked

### Important note about Docker on macOS/Windows

LAN multicast + Distributed Erlang are usually easiest when running **on the host network**.
On macOS/Windows Docker, networking often prevents multicast discovery between devices.

If your goal is “phones on the same Wi‑Fi,” install Elixir locally (or run Firefly on a small Linux box / Raspberry Pi on the LAN).

## Architecture map

- **Swarm + timing**
  - `lib/firefly/swarm_conductor.ex`
  - `lib/firefly/swarm/voice.ex`
  - `lib/firefly/swarm/voice_supervisor.ex`
- **Distributed clustering**
  - `config/runtime.exs` (node boot + `:libcluster` gossip topology)
  - `lib/firefly/application.ex` (starts `Cluster.Supervisor`)
- **UI**
  - `lib/firefly_web/live/swarm_live.ex`
  - `assets/js/firefly_audio.js`
  - `assets/js/firefly_swarm_viz.js`

## Production build

Build and run the release container:

```bash
docker build -t firefly .
docker run --rm -p 4000:4000 \
  -e PHX_SERVER=true \
  -e SECRET_KEY_BASE="$(openssl rand -hex 32)" \
  firefly
```

