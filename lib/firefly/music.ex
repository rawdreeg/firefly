defmodule Firefly.Music do
  @moduledoc """
  Minimal musical helpers.

  We keep this intentionally simple: pick pitches from a few scales and
  convert MIDI note numbers to frequencies (Hz).
  """

  @type scale :: :pentatonic | :major | :minor | :chromatic

  @scales %{
    pentatonic: [0, 2, 4, 7, 9],
    major: [0, 2, 4, 5, 7, 9, 11],
    minor: [0, 2, 3, 5, 7, 8, 10],
    chromatic: Enum.to_list(0..11)
  }

  @keys %{
    c: 0,
    :"c#" => 1,
    "c#" => 1,
    d: 2,
    :"d#" => 3,
    "d#" => 3,
    e: 4,
    f: 5,
    :"f#" => 6,
    "f#" => 6,
    g: 7,
    :"g#" => 8,
    "g#" => 8,
    a: 9,
    :"a#" => 10,
    "a#" => 10,
    b: 11
  }

  def key_offset(key) when is_atom(key), do: Map.fetch!(@keys, key)
  def key_offset(key) when is_binary(key), do: Map.fetch!(@keys, key)

  def midi_to_hz(midi) when is_integer(midi) do
    440.0 * :math.pow(2.0, (midi - 69) / 12)
  end

  def random_midi_in_scale(scale, key, {low_midi, high_midi})
      when is_atom(scale) and (is_atom(key) or is_binary(key)) and is_integer(low_midi) and
             is_integer(high_midi) do
    intervals = Map.get(@scales, scale, @scales.pentatonic)
    key_pc = key_offset(key)

    # pick an octave+degree within range
    midi = Enum.random(low_midi..high_midi)
    pc = rem(midi, 12)

    nearest =
      intervals
      |> Enum.map(&rem(&1 + key_pc, 12))
      |> Enum.min_by(fn target_pc -> distance_pc(pc, target_pc) end)

    midi + (nearest - pc)
  end

  defp distance_pc(a, b) do
    d = abs(a - b)
    min(d, 12 - d)
  end
end
