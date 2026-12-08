## Main: builds the room, camera, avatar and the whole UI in code (no .tscn
## hand-editing needed) and connects them to the Bus.
##
## Command-line flags (after `--`):
##   --selftest    run the automated Milestone-1 checks, write the report and quit
##   --benchmark   run the LLM benchmark on startup
extends Node

const PANEL_FRACTION := 0.40

var room: Room = null
var rig: CameraRig = null
var avatar: AvatarController = null
var importer: FileImport = null
var selftest: SelfTest = null

var ui_root: Control = null
var panel: PanelContainer = null
var tabs: TabContainer = null
var hud: Label = null
var chat_log: RichTextLabel = null
var input_line: LineEdit = null
var send_btn: Button = null
var stop_btn: Button = null
var tag_label: Label = null
var stats_label: Label = null
var avatar_opt: OptionButton = null
var model_opt: OptionButton = null
var backend_opt: OptionButton = null
var voice_opt: OptionButton = null
var debug_check: CheckBox = null
var info_label: Label = null
var diag_log: RichTextLabel = null
var file_dialog: FileDialog = null

var _avatars: Array = []
var _llm_text: String = "LLM: stopped"
var _busy_ui: bool = false
var _last_tags: Array = []


func _ready() -> void:
	Engine.max_fps = int(Config.get_value("render.max_fps", 60))
	get_window().content_scale_factor = _ui_scale()
	if Paths.is_android():
		Paths.ensure_dir(Paths.android_external_models_dir())

	room = Room.new()
	add_child(room)
	rig = CameraRig.new()
	add_child(rig)
	avatar = AvatarController.new()
	add_child(avatar)
	importer = FileImport.new()
	add_child(importer)
	selftest = SelfTest.new()
	selftest.avatar = avatar
	selftest.room = room
	add_child(selftest)

	_build_ui()
	_connect_signals()
	get_window().size_changed.connect(_layout)

	await get_tree().process_frame
	_layout()
	_populate_settings()
	_load_initial_avatar()
	_chat_system("Welcome! Type a message below once the language model shows 'ready'.")
	_run_startup_probes()
	_handle_cli()


func _ui_scale() -> float:
	var dpi: int = DisplayServer.screen_get_dpi()
	if Paths.is_android():
		return clampf(float(dpi) / 160.0, 1.0, 3.5) * 0.9
	return 1.5 if dpi >= 140 else 1.0


# ----------------------------------------------------------------- UI build --

func _build_ui() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)
	ui_root = Control.new()
	ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui_root)

	hud = Label.new()
	hud.position = Vector2(10, 8)
	hud.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
	hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	hud.add_theme_constant_override("outline_size", 4)
	hud.add_theme_font_size_override("font_size", 13)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_root.add_child(hud)

	panel = PanelContainer.new()
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.11, 0.86)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", sb)
	ui_root.add_child(panel)

	tabs = TabContainer.new()
	panel.add_child(tabs)
	tabs.add_child(_build_chat_tab())
	tabs.set_tab_title(0, "Chat")
	tabs.add_child(_build_settings_tab())
	tabs.set_tab_title(1, "Settings")
	tabs.add_child(_build_diag_tab())
	tabs.set_tab_title(2, "Diagnostics")

	file_dialog = FileDialog.new()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.filters = PackedStringArray(["*.gguf ; GGUF language models"])
	file_dialog.use_native_dialog = true
	file_dialog.title = "Choose a .gguf model"
	file_dialog.file_selected.connect(_on_model_file_selected)
	ui_root.add_child(file_dialog)


func _build_chat_tab() -> Control:
	var box: VBoxContainer = VBoxContainer.new()
	box.name = "ChatTab"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log = RichTextLabel.new()
	chat_log.scroll_following = true
	chat_log.selection_enabled = true
	chat_log.fit_content = false
	chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(chat_log)
	tag_label = Label.new()
	tag_label.text = "intents: -"
	tag_label.add_theme_font_size_override("font_size", 11)
	tag_label.add_theme_color_override("font_color", Color(0.65, 0.8, 1.0))
	tag_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(tag_label)
	stats_label = Label.new()
	stats_label.text = "TTFT: - | tok/s: -"
	stats_label.add_theme_font_size_override("font_size", 11)
	stats_label.add_theme_color_override("font_color", Color(0.7, 0.9, 0.7))
	box.add_child(stats_label)
	var row: HBoxContainer = HBoxContainer.new()
	box.add_child(row)
	input_line = LineEdit.new()
	input_line.placeholder_text = "Say something..."
	input_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_line.text_submitted.connect(_on_submit)
	row.add_child(input_line)
	send_btn = Button.new()
	send_btn.text = "Send"
	send_btn.pressed.connect(func() -> void: _on_submit(input_line.text))
	row.add_child(send_btn)
	stop_btn = Button.new()
	stop_btn.text = "Stop"
	stop_btn.pressed.connect(func() -> void: Bus.publish(Messages.BRAIN_CANCEL, {}))
	row.add_child(stop_btn)
	return box


func _build_settings_tab() -> Control:
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "SettingsTab"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)

	box.add_child(_heading("Avatar (hot-swap)"))
	avatar_opt = OptionButton.new()
	avatar_opt.item_selected.connect(_on_avatar_selected)
	box.add_child(avatar_opt)
	debug_check = CheckBox.new()
	debug_check.text = "Show skeleton overlay (F2)"
	debug_check.toggled.connect(func(on: bool) -> void: avatar.set_skeleton_debug(on))
	box.add_child(debug_check)

	box.add_child(_heading("Language model (hot-swap)"))
	model_opt = OptionButton.new()
	model_opt.item_selected.connect(_on_model_selected)
	box.add_child(model_opt)
	backend_opt = OptionButton.new()
	for b in ["auto", "cpu", "vulkan"]:
		backend_opt.add_item(b)
	backend_opt.item_selected.connect(_on_backend_selected)
	box.add_child(backend_opt)
	box.add_child(_button("Load model file...", _on_pick_model))
	box.add_child(_button("Refresh model list", _populate_models))
	box.add_child(_button("Run benchmark (choose LLM tier)", _on_run_benchmark))
	box.add_child(_button("Restart language model", func() -> void: Brain.reload_llm()))
	box.add_child(_button("Stop language model", func() -> void: Brain.stop_llm()))
	info_label = Label.new()
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.add_theme_font_size_override("font_size", 11)
	box.add_child(info_label)

	box.add_child(_heading("Voice (selection stored now; speech arrives in Milestone 2)"))
	voice_opt = OptionButton.new()
	voice_opt.item_selected.connect(_on_voice_selected)
	box.add_child(voice_opt)
	return scroll


func _build_diag_tab() -> Control:
	var box: VBoxContainer = VBoxContainer.new()
	box.name = "DiagnosticsTab"
	var row1: HFlowContainer = HFlowContainer.new()
	box.add_child(row1)
	row1.add_child(_button("Run self-test", _on_run_selftest))
	row1.add_child(_button("Hardware probe", _on_hw_probe))
	row1.add_child(_button("Socket audit", _on_socket_audit))
	row1.add_child(_button("Nav probe", _on_nav_probe))
	row1.add_child(_button("Avatar audit", _on_avatar_audit))
	row1.add_child(_button("Write report", _on_write_report))
	row1.add_child(_button("Bus history", _on_bus_history))
	diag_log = RichTextLabel.new()
	diag_log.scroll_following = true
	diag_log.selection_enabled = true
	diag_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(diag_log)
	return box


func _heading(text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(text: String, cb: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


func _layout() -> void:
	var size: Vector2 = ui_root.get_viewport_rect().size
	if size.x >= size.y: # landscape: panel on the right
		panel.position = Vector2(size.x * (1.0 - PANEL_FRACTION), 0.0)
		panel.size = Vector2(size.x * PANEL_FRACTION, size.y)
		rig.set_view_shift(Vector2(PANEL_FRACTION, 0.0))
	else:                # portrait: panel at the bottom
		var h: float = size.y * 0.5
		panel.position = Vector2(0.0, size.y - h)
		panel.size = Vector2(size.x, h)
		rig.set_view_shift(Vector2(0.0, 0.5))


# ------------------------------------------------------------------ signals --

func _connect_signals() -> void:
	Bus.subscribe(Messages.BRAIN_TURN_STARTED, _on_turn_started)
	Bus.subscribe(Messages.BRAIN_TEXT, _on_brain_text)
	Bus.subscribe(Messages.BRAIN_TURN_DONE, _on_turn_done)
	Bus.subscribe(Messages.BRAIN_ERROR, _on_brain_error)
	Bus.subscribe(Messages.SYS_TELEMETRY, _on_telemetry)
	Bus.subscribe(Messages.BODY_EMOTION, _on_intent_emotion)
	Bus.subscribe(Messages.BODY_GESTURE, _on_intent_gesture)
	Bus.subscribe(Messages.BODY_GAZE, _on_intent_gaze)
	Bus.subscribe(Messages.VOICE_NONVERBAL, _on_intent_nonverbal)
	Bus.subscribe(Messages.SYS_CONFIG_CHANGED, _on_config_changed)
	Brain.llm_state_changed.connect(_on_llm_state)
	Brain.models_changed.connect(_populate_models)
	avatar.avatar_loaded.connect(_on_avatar_loaded)
	avatar.avatar_failed.connect(func(msg: String) -> void: _chat_system("Avatar problem: " + msg))
	importer.progress.connect(func(pct: float, text: String) -> void: info_label.text = "%s (%.0f%%)" % [text, pct])
	importer.finished.connect(_on_import_finished)
	selftest.step.connect(func(text: String) -> void: _diag(text))


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F2:
			debug_check.button_pressed = not debug_check.button_pressed


# --------------------------------------------------------------- chat logic --

func _on_submit(text: String) -> void:
	var t: String = text.strip_edges()
	if t == "":
		return
	input_line.text = ""
	_chat_line("You", t, Color(0.6, 0.85, 1.0))
	Bus.publish(Messages.USER_TEXT, {"text": t, "source": "typed"})


func _chat_line(who: String, text: String, color: Color) -> void:
	chat_log.push_color(color)
	chat_log.add_text(who + ": ")
	chat_log.pop()
	chat_log.add_text(text + "\n")


func _chat_system(text: String) -> void:
	chat_log.push_color(Color(0.7, 0.7, 0.7))
	chat_log.push_italics()
	chat_log.add_text(text + "\n")
	chat_log.pop()
	chat_log.pop()


func _on_turn_started(_p: Dictionary) -> void:
	chat_log.push_color(Color(1.0, 0.8, 0.9))
	chat_log.add_text(str(Config.get_value("companion.name", "Mira")) + ": ")
	chat_log.pop()
	tag_label.text = "intents: ..."
	_last_tags.clear()


func _on_brain_text(p: Dictionary) -> void:
	chat_log.add_text(str(p["text"]))


func _on_turn_done(p: Dictionary) -> void:
	chat_log.add_text("\n")
	var suffix: String = " (stopped)" if bool(p.get("cancelled", false)) else ""
	stats_label.text = "TTFT: %.0f ms | %.1f tok/s | %d tokens | total %.1f s%s" % [
		p["ttft_ms"], p["tok_s"], p["tokens"], float(p["total_ms"]) / 1000.0, suffix]


func _on_brain_error(p: Dictionary) -> void:
	chat_log.push_color(Color(1.0, 0.45, 0.45))
	chat_log.add_text("\n[error] " + str(p["message"]) + "\n")
	chat_log.pop()


func _note_intent(text: String) -> void:
	_last_tags.append(text)
	tag_label.text = "intents: " + " | ".join(PackedStringArray(_last_tags))


func _on_intent_emotion(p: Dictionary) -> void:
	_note_intent("emo:%s %.1f" % [p["name"], p["intensity"]])


func _on_intent_gesture(p: Dictionary) -> void:
	_note_intent("g:" + str(p["name"]))


func _on_intent_gaze(p: Dictionary) -> void:
	_note_intent("gaze:" + str(p["target"]))


func _on_intent_nonverbal(p: Dictionary) -> void:
	_note_intent("nv:" + str(p["name"]))


func _on_telemetry(p: Dictionary) -> void:
	var avail: float = float(p.get("ram_avail_mb", -1.0))
	hud.text = "%s   |   %.0f fps   |   app %.0f MB (LLM %.0f MB) / budget %.0f MB   |   free RAM %s" % [
		_llm_text, p["fps"], p.get("total_app_mb", 0.0), p.get("llm_mb", 0.0), p.get("budget_mb", 0.0),
		("%.0f MB" % avail) if avail >= 0.0 else "n/a"]


func _on_llm_state(state: String, info: String) -> void:
	_llm_text = "LLM: %s" % state
	if state == LlamaHost.STATE_READY:
		_llm_text += " (%s, %s)" % [str(Brain.active_model.get("id", "?")), Brain.active_backend]
		_chat_system("Language model ready: %s on %s. %s" % [str(Brain.active_model.get("label", "?")), Brain.active_backend, info])
	elif state == LlamaHost.STATE_ERROR:
		_chat_system("Language model problem: " + info)
	_populate_models()


# ----------------------------------------------------------- settings logic --

func _populate_settings() -> void:
	_avatars = AvatarController.list_avatars()
	avatar_opt.clear()
	if _avatars.is_empty():
		avatar_opt.add_item("(no avatars found - see README step 6)")
	for i in range(_avatars.size()):
		avatar_opt.add_item(str(_avatars[i]["label"]))
		avatar_opt.set_item_metadata(i, _avatars[i]["path"])
	var cur: String = str(Config.get_value("avatar.path", ""))
	for i in range(_avatars.size()):
		if _avatars[i]["path"] == cur:
			avatar_opt.select(i)
	_populate_models()
	var backend: String = str(Config.get_value("llm.backend", "auto"))
	for i in range(backend_opt.item_count):
		if backend_opt.get_item_text(i) == backend:
			backend_opt.select(i)
	voice_opt.clear()
	var vf: FileAccess = FileAccess.open("res://config/voices.json", FileAccess.READ)
	if vf != null:
		var voices: Variant = ConfigStore.parse_json_dict(vf.get_as_text()).get("voices", [])
		var wanted: String = str(Config.get_value("voice.id", "af_heart"))
		if voices is Array:
			for v in voices:
				voice_opt.add_item(str(v["label"]))
				voice_opt.set_item_metadata(voice_opt.item_count - 1, str(v["id"]))
				if str(v["id"]) == wanted:
					voice_opt.select(voice_opt.item_count - 1)


func _populate_models() -> void:
	if model_opt == null:
		return
	model_opt.clear()
	model_opt.add_item("Auto (benchmark result / best that fits)")
	model_opt.set_item_metadata(0, "auto")
	var wanted: String = str(Config.get_value("llm.model_id", "auto"))
	for i in range(Brain.models.size()):
		var m: Dictionary = Brain.models[i]
		model_opt.add_item("%s  [%d MB]" % [m["label"], int(float(m["size_bytes"]) / 1048576.0)])
		model_opt.set_item_metadata(model_opt.item_count - 1, str(m["id"]))
		if str(m["id"]) == wanted:
			model_opt.select(model_opt.item_count - 1)
	if Brain.models.is_empty():
		info_label.text = "No models found. Put a .gguf into: " + ", ".join(PackedStringArray(ModelRegistry.model_dirs().slice(0, 3)))


func _load_initial_avatar() -> void:
	if _avatars.is_empty():
		_chat_system("No avatar found. Put a .vrm into the project's avatars/ folder, open the project once in the Godot editor to import it, then restart.")
		return
	var wanted: String = str(Config.get_value("avatar.path", ""))
	var path: String = str(_avatars[0]["path"])
	for a in _avatars:
		if a["path"] == wanted:
			path = wanted
	avatar.load_avatar(path)


func _on_avatar_selected(index: int) -> void:
	if index < 0 or index >= _avatars.size():
		return
	Config.set_value("avatar.path", str(_avatars[index]["path"]))


func _on_model_selected(index: int) -> void:
	Config.set_value("llm.model_id", str(model_opt.get_item_metadata(index)))


func _on_backend_selected(index: int) -> void:
	Config.set_value("llm.backend", backend_opt.get_item_text(index))


func _on_voice_selected(index: int) -> void:
	Config.set_value("voice.id", str(voice_opt.get_item_metadata(index)))
	_chat_system("Voice set to '%s' (speech output arrives in Milestone 2)." % str(voice_opt.get_item_metadata(index)))


func _on_config_changed(p: Dictionary) -> void:
	if str(p["key"]) == "avatar.path":
		var path: String = str(p.get("value", ""))
		if path != "" and path != avatar.current_path:
			avatar.load_avatar(path)


func _on_avatar_loaded(report: Dictionary) -> void:
	var ok: bool = bool(report.get("render_ok", false))
	_chat_system("Avatar '%s' loaded: %d bones, fingers %d/%d, spine %s, %d triangles%s" % [
		str(report["path"]).get_file(), report["bone_count"], report["fingers_left"], report["fingers_right"],
		"OK" if (report["spine_chain"] as Array).size() >= 4 else "INCOMPLETE", report["triangles"],
		"" if ok else "  - WARNING: skeleton check failed, see Diagnostics > Avatar audit"])
	_diag(_pretty(report))


func _on_pick_model() -> void:
	file_dialog.popup_centered_ratio(0.8)


func _on_model_file_selected(path: String) -> void:
	info_label.text = "importing " + path.get_file() + " ..."
	importer.import_model(path)


func _on_import_finished(success: bool, message: String, _path: String) -> void:
	info_label.text = ("Model import OK: " if success else "Model import FAILED: ") + message
	if success:
		Brain.refresh_models()


# -------------------------------------------------------------- diagnostics --

func _diag(text: String) -> void:
	if diag_log == null:
		return
	diag_log.add_text(text + "\n")


func _pretty(d: Variant) -> String:
	return JSON.stringify(d, "  ")


func _run_startup_probes() -> void:
	var builds: Dictionary = {}
	for b in Brain.host.installed_backends():
		builds[b] = Brain.host.find_binary(b)
	await Governor.probe_hardware(builds)
	var nav: Dictionary = await room.probe_navigation()
	AppLog.info("Room", "navmesh stub path test: %s" % str(nav))


func _on_hw_probe() -> void:
	var builds: Dictionary = {}
	for b in Brain.host.installed_backends():
		builds[b] = Brain.host.find_binary(b)
	_diag("probing hardware and llama-server builds ...")
	var hw: Dictionary = await Governor.probe_hardware(builds)
	_diag(_pretty(hw))


func _on_socket_audit() -> void:
	var res: Dictionary = SocketAudit.run([OS.get_process_id(), Brain.host.pid])
	_diag("SOCKET AUDIT: %s\n%s" % ["PASS" if bool(res["pass"]) else "FAIL", _pretty(res)])


func _on_nav_probe() -> void:
	_diag("NAV: " + str(await room.probe_navigation()))


func _on_avatar_audit() -> void:
	_diag(_pretty(avatar.report) if not avatar.report.is_empty() else "no avatar loaded")


func _on_write_report() -> void:
	var path: String = Governor.write_report({"benchmark": Brain.bench.last_result})
	_diag("report written: " + path)


func _on_bus_history() -> void:
	var lines: Array = []
	for h in Bus.history.slice(maxi(0, Bus.history.size() - 30)):
		if h["topic"] != Messages.SYS_TELEMETRY and h["topic"] != Messages.BRAIN_TOKEN:
			lines.append("%d  %s  %s" % [h["t"], h["topic"], JSON.stringify(h["payload"])])
	_diag("\n".join(PackedStringArray(lines)) if not lines.is_empty() else "bus is quiet")


func _on_run_selftest() -> void:
	if selftest.running:
		return
	tabs.current_tab = 2
	_diag("=== SELF-TEST START ===")
	var summary: Dictionary = await selftest.run()
	_diag("=== SELF-TEST %s ===" % ("PASS" if bool(summary.get("passed", false)) else "FAIL"))


func _on_run_benchmark() -> void:
	if _busy_ui or Brain.bench.running:
		return
	_busy_ui = true
	tabs.current_tab = 2
	_diag("=== BENCHMARK START (takes a few minutes; the app stays responsive) ===")
	var cb: Callable = func(text: String) -> void: _diag(text)
	Brain.bench.progress.connect(cb)
	var result: Dictionary = await Brain.run_benchmark(bool(Config.get_value("benchmark.try_vulkan", true)))
	Brain.bench.progress.disconnect(cb)
	if result.has("error"):
		_diag("benchmark could not run: " + str(result["error"]))
	else:
		_diag(_pretty(result.get("decision", {})))
		_populate_settings()
		await Brain.start_llm()
	_busy_ui = false


func _handle_cli() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.has("--benchmark"):
		await _on_run_benchmark()
	if args.has("--selftest"):
		var summary: Dictionary = await selftest.run()
		await get_tree().create_timer(0.5).timeout
		get_tree().quit(0 if bool(summary.get("passed", false)) else 1)
