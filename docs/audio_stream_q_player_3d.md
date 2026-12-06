# AudioStreamQPlayer3D

`AudioStreamQPlayer3D` is a higher-quality, HRTF-based alternative to Godot's
`AudioStreamPlayer3D`. It deliberately keeps the familiar player-shaped API so
ordinary scene and gameplay code needs as little change as possible.

It is not a subclass of `AudioStreamPlayer3D`. It is a `Node3D` scene containing
an `AudioStreamPlayer`, a velocity tracker, and a spatial processing bus. Code
typed specifically as `AudioStreamPlayer3D`, engine APIs that require that exact
class, and `is AudioStreamPlayer3D` checks must be changed.

## Compatibility

| Surface | Status | Difference from `AudioStreamPlayer3D` |
| --- | --- | --- |
| `stream`, `autoplay`, `playing`, `stream_paused` | Compatible | Forwarded to the internal stream player. |
| `play()`, `seek()`, `stop()` and playback queries | Compatible | Same public signatures. |
| `finished` | Compatible | Forwarded from the internal stream player. |
| `volume_db`, `volume_linear`, `pitch_scale` | Compatible | Volume is applied before HRTF rendering. |
| `max_polyphony` | Compatible | All voices share the node's position and one effect chain. |
| `bus` | Functionally compatible | Selects the destination of the private processing bus, not the internal player's immediate source bus. |
| `spatial_effect_bus` | Addon extension | Chooses an existing two-effect bus, constructs a private one at runtime, or constructs an inspectable authored bus immediately in the editor. |
| `playback_type` | Backend-dependent | The native/Web fallback honors it. Steam's bus-effect backend always uses Stream internally because Sample playback bypasses Godot bus effects. |
| `attenuation_model`, `unit_size` | Mostly compatible | Evaluated by the addon and supplied to Steam Direct. The current logarithmic curve needs closer parity testing. |
| `max_distance` | Audible behavior compatible | Fades to silence, but currently does not stop source mixing to save CPU. |
| `panning_strength` | Functionally compatible | Controls Steam Audio's per-source HRTF spatial blend directly. The default `1.0` gives full HRTF; values above `1.0` clamp to full HRTF. It intentionally ignores the project-wide `audio/general/3d_panning_strength`, which calibrates Godot's speaker amplitude panner. |
| emission-angle properties | Functionally compatible | Applied as broadband directivity gain rather than Godot's attenuation filter. |
| `doppler_tracking` | Partially compatible | Disabled versus enabled is respected, but Idle and Physics modes currently both update on physics ticks. Listener motion needs the included `VelocityTracker3D`. |
| attenuation-filter properties | Stored compatibility placeholders | Steam's three-band physical air absorption replaces Godot's single cutoff/attenuation filter. These two values currently do not change DSP. |

## Direct-only release scope

The deployable player intentionally contains only Steam Direct followed by the
point-source HRTF. The reflection/Ambisonic experiment is excluded from the
compiled extension and player API while its ownership, simulation, and gain
contracts remain under investigation. This keeps the replacement surface close
to `AudioStreamPlayer3D` and avoids shipping experimental room processing.

The current renderer also differs in these important ways:

- Output is stereo binaural audio for headphones. It is not a 5.1/7.1 speaker
  renderer.
- Stereo input is folded to one mono point source. A spatial stereo source would
  need two source positions or an explicit spread model.
- The native effects size their Steam Audio processors and buffers from Godot's
  current processing block and rebuild them if its frame count changes.
- Distance-of-flight delay, geometry occlusion, material transmission,
  reflections, and pathing are not automatically calculated by the player.
- The listener and source parameters are updated once per physics tick. Effect
  parameters are sampled atomically by the audio thread once per audio block.

## Substitution strategy

For an existing scene, replace an `AudioStreamPlayer3D` node with an instance of
`audio_stream_q_player_3d.tscn`, retain its node name, and copy the compatible
properties. Existing `$Path/To/Player` lookups and duck-typed calls can remain
unchanged. Replace strict annotations such as:

```gdscript
@onready var voice: AudioStreamPlayer3D = $Voice
```

with `AudioStreamQPlayer3D`, `Node3D`, or an untyped reference as appropriate.
The two classes cannot be transparently exchanged where a method argument,
exported property, or engine subsystem explicitly requires `AudioStreamPlayer3D`.

Avoid creating and destroying large numbers of these nodes every frame. With
**Construct Runtime**, each runtime node creates a private Godot bus and two
native effect processors. For
long-lived world sounds and VoIP talkers this makes ownership and parameter
isolation simple; highly transient one-shot sounds will eventually benefit from
pooling.

## Spatial effect bus routing

`bus` and `spatial_effect_bus` are bus-name dropdowns populated from the active
Godot audio layout. `bus` is the final destination, matching the position of the
native player's bus field in the Inspector. `spatial_effect_bus` controls the
intermediate two-effect chain:

- **Construct Runtime** leaves the editor layout untouched, creates a uniquely
  named `QPlayerBus_<instance id>` when the game runs, and removes it with the
  player. Use this mode for scenes exported to Web or any platform where the
  Steam extension may be absent.
- **Construct Now** creates a uniquely named bus immediately, assigns it to
  the node, and leaves it in the audio layout so it can be inspected and saved.
  Its ID is derived from the saved scene path and node path, so ownership can be
  recognized after reopening the scene. Selecting another spatial effect bus
  removes the generated bus. Buses selected from the existing-bus list are
  never deleted by the player. Unsaved scenes fall back to a transient instance
  ID until they have a stable path.
- Selecting a named bus attaches the player to an already-authored effect chain.

An authored bus containing Steam-native resources is intentionally not portable
to a target without the GDExtension: Godot loads the bus layout before QPlayer
can select its native fallback. Keep such buses in native-only editor/demo
layouts rather than cross-platform game layouts.

When a valid chain is attached, the Inspector adds an expandable **Spatial
Effect Bus Effects** section containing read-only references to Direct Path and
HRTF Spatializer. Expanding those
resources exposes the actual live effect parameters. They are references to the
bus resources, not copies owned or serialized by the player scene.

## Performance work still available

- Cache listener transforms and velocities once per update rather than once per
  source.
- Skip parameter writes for stationary sources and unchanged listeners.
- Pool or share immutable Steam Audio HRTF data while retaining per-source
  binaural filter state.
- Cull processing outside `max_distance` instead of merely supplying zero gain.
- Avoid repeated bus creation for pooled or short-lived sources.
- Measure nearest versus bilinear HRTF interpolation on the target VR hardware.

## References

- [Godot `AudioStreamPlayer3D` class reference](https://docs.godotengine.org/en/4.7/classes/class_audiostreamplayer3d.html)
- [Godot GDExtension documentation system](https://docs.godotengine.org/en/4.7/tutorials/scripting/cpp/gdextension_docs_system.html)
