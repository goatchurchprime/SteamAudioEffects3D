extends SceneTree

const TEST_BUS := &"__QPlayerPublicationSmoke"
const RUN_SECONDS := 12.0
const STARTUP_FRAMES := 48000

var input_capture: AudioEffectCapture
var output_capture: AudioEffectCapture
var expected_gain := 0.0
var total_frames := 0
var compared_frames := 0
var maximum_residual := 0.0
var maximum_ratio_error := 0.0
var nonfinite_count := 0

func _initialize() -> void:
	call_deferred("_run")

func _make_capture() -> AudioEffectCapture:
	var capture := AudioEffectCapture.new()
	capture.buffer_length = RUN_SECONDS + 2.0
	return capture

func _run() -> void:
	var existing := AudioServer.get_bus_index(TEST_BUS)
	if existing >= 0:
		AudioServer.remove_bus(existing)
	AudioServer.add_bus()
	var bus_index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus_index, TEST_BUS)
	AudioServer.set_bus_send(bus_index, &"Master")

	input_capture = _make_capture()
	var direct_effect := ClassDB.instantiate("AudioEffectSteamDirect") as AudioEffect
	output_capture = _make_capture()
	var hrtf := ClassDB.instantiate("AudioEffectSteamSpatial") as AudioEffect
	assert(direct_effect != null and hrtf != null, "Steam effect classes must be available")
	direct_effect.set("distance_attenuation_enabled", true)
	direct_effect.set("air_absorption_enabled", false)
	direct_effect.set("directivity_enabled", false)
	direct_effect.set("occlusion_enabled", false)
	direct_effect.set("transmission_enabled", false)
	AudioServer.add_bus_effect(bus_index, input_capture, 0)
	AudioServer.add_bus_effect(bus_index, direct_effect, 1)
	AudioServer.add_bus_effect(bus_index, output_capture, 2)
	AudioServer.add_bus_effect(bus_index, hrtf, 3)
	AudioServer.set_bus_effect_enabled(bus_index, 3, false)

	var scene := Node3D.new()
	root.add_child(scene)
	var listener := AudioListener3D.new()
	scene.add_child(listener)
	listener.make_current()

	var packed := load("res://addons/steam_spatial/audio_stream_q_player_3d.tscn") as PackedScene
	var player := packed.instantiate() as AudioStreamQPlayer3D
	player.stream = load("res://Intro.mp3")
	player.spatial_effect_bus = TEST_BUS
	player.unit_size = 10.0
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.position = Vector3(449.89563, 1.7484043, 3.8769202)
	scene.add_child(player)
	await process_frame

	# QPlayer owns these properties; disable unrelated stages after it has attached
	# so this test isolates its continuously published distance attenuation.
	direct_effect.set("air_absorption_enabled", false)
	direct_effect.set("directivity_enabled", false)
	direct_effect.set("occlusion_enabled", false)
	direct_effect.set("transmission_enabled", false)
	player._update_spatialization()
	expected_gain = float(direct_effect.get("distance_attenuation"))
	assert(expected_gain < 0.03, "Test source must be far enough to expose a unity reset")
	player.play()

	var deadline := Time.get_ticks_msec() + int(RUN_SECONDS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		_drain()
		await process_frame
	_drain()

	assert(compared_frames > 48000, "Insufficient captured audio for publication test")
	assert(nonfinite_count == 0, "Concurrent updates produced non-finite samples")
	assert(maximum_residual < 0.0001,
			"Audio thread observed an intermediate distance value: residual=%s" % maximum_residual)
	assert(maximum_ratio_error < 0.001,
			"Audio thread observed an intermediate gain generation: error=%s" % maximum_ratio_error)

	player.stop()
	scene.queue_free()
	await process_frame
	AudioServer.remove_bus(AudioServer.get_bus_index(TEST_BUS))
	input_capture = null
	output_capture = null
	direct_effect = null
	hrtf = null
	player = null
	packed = null
	await create_timer(0.2).timeout
	print("Continuous parameter publication smoke passed: frames=", compared_frames,
			" residual=", maximum_residual, " ratio_error=", maximum_ratio_error)
	quit()

func _drain() -> void:
	var count := mini(input_capture.get_frames_available(), output_capture.get_frames_available())
	if count <= 0:
		return
	var input := input_capture.get_buffer(count)
	var output := output_capture.get_buffer(count)
	var frame_count := mini(input.size(), output.size())
	for index in frame_count:
		var frame_number := total_frames + index
		var source: Vector2 = input[index]
		var result: Vector2 = output[index]
		if not is_finite(source.x) or not is_finite(source.y) or not is_finite(result.x) or not is_finite(result.y):
			nonfinite_count += 1
			continue
		if frame_number < STARTUP_FRAMES:
			continue
		compared_frames += 1
		maximum_residual = maxf(maximum_residual, absf(result.x - source.x * expected_gain))
		maximum_residual = maxf(maximum_residual, absf(result.y - source.y * expected_gain))
		if absf(source.x) > 0.0001:
			maximum_ratio_error = maxf(maximum_ratio_error, absf(result.x / source.x - expected_gain))
		if absf(source.y) > 0.0001:
			maximum_ratio_error = maxf(maximum_ratio_error, absf(result.y / source.y - expected_gain))
	total_frames += frame_count
