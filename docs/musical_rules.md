# Firefly musical rules

Firefly is a **distributed musical instrument**: each device is a *firefly*, and each note is a *blink* (light + sound).

## Event model

- **Beat events** are broadcast on `swarm:beat` by `Firefly.SwarmConductor`:
  - `bpm`
  - `play_at_ms` (a small lookahead time in the future for stable scheduling)
  - `energy` (0..1, “time of night”)
  - `global_filter_hz`, `global_reverb` (shared ambience controls)
- **Note events** are broadcast on `swarm:notes` by `Firefly.Swarm.Voice`:
  - `timestamp` (server time in ms, used by clients to schedule audio)
  - `pitch`, `duration`, `velocity`
  - `role`, `color`, `waveform` (e.g. `triangle`, `sine`, `fm`, `noise`)

## Core musical rules (current)

- **Density adaptation**: each firefly blinks with probability

\[
p = \frac{d}{\sqrt{N}}
\]

Where:
- \(d \in [0, 1]\) is the device’s `blink_density`
- \(N\) is the current swarm size (Presence count)

- **Timing synchronization (Kuramoto-inspired)**:
  - Each voice maintains a phase \(\theta \in [0, 2\pi)\)
  - On each beat, it gently adjusts toward the circular mean phase of recent blinks
  - Coupling strength is driven by `sync_strength` (and rises slightly with `energy`)

- **Rhythm locking**:
  - As `sync_strength` increases, offsets snap toward stable subdivisions (quarter-beat grid)

- **Call-and-response**:
  - Harmony reacts to recently heard pitches (simple 3rds/5ths) to create consonant echoes

- **Time-of-night energy**:
  - `energy` rises and falls slowly over time
  - As energy rises, activity, note length, and shimmer increase smoothly

## Sound design rules (current)

- **Local synthesis** (Web Audio): each device synthesizes its own sound locally.
- **Timbre by role**:
  - Percussion uses **noise**
  - Ambient/Harmony may use **FM** at higher energy for shimmer
- **Global ambience**:
  - A shared lowpass and reverb amount are broadcast by the alpha device and applied on all clients

## Extending Firefly

Ideas that fit the model without changing the architecture:
- **Clustering**: sub-swarms with tighter coupling within each cluster
- **Energy “biomes”**: forest/pond/meadow timbre presets (noise colors, FM depth, delay character)
- **Phrase-level call-and-response**: short motifs with mirrored/rotated variations


