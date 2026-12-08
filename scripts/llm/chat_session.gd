## ChatSession: holds the conversation, streams one turn at a time from
## llama-server, splits the stream into clean text + inline tags and publishes
## everything on the Bus. Also records per-turn metrics (TTFT, tok/s) to
## user://logs/chat_metrics.csv.
class_name ChatSession
extends Node

signal turn_finished(result: Dictionary)

var client: LlmClient = null
var model_id: String = ""
var backend: String = "cpu"
var busy: bool = false
var history: Array = []        # [{role, content}] user/assistant only
var system_prompt: String = ""

var _turn_id: int = 0
var _meter: StreamMeter = null
var _parser: TagParser = null
var _raw_text: String = ""
var _clean_text: String = ""
var _think_state: int = 0      # 0 undecided, 1 pass-through, 2 inside <think>
var _think_buf: String = ""
var _metrics_file: FileAccess = null
var _current_user_text: String = ""
var _cancel_requested: bool = false


func _ready() -> void:
	system_prompt = PersonaPrompt.build(str(Config.get_value("companion.name", "Mira")), str(Config.get_value("companion.user_name", "")))


func rebuild_prompt() -> void:
	system_prompt = PersonaPrompt.build(str(Config.get_value("companion.name", "Mira")), str(Config.get_value("companion.user_name", "")))


func clear_history() -> void:
	history.clear()


## Sends a user message. Returns the turn id, or -1 if busy / no client.
func send_user_text(text: String) -> int:
	var clean: String = text.strip_edges()
	if clean == "" or client == null:
		return -1
	if busy:
		AppLog.warn("ChatSession", "ignored message while a reply is streaming")
		return -1
	busy = true
	_cancel_requested = false
	_turn_id += 1
	_current_user_text = clean
	_raw_text = ""
	_clean_text = ""
	_think_state = 0
	_think_buf = ""
	_parser = TagParser.new(Messages.VOCAB)

	var messages: Array = [{"role": "system", "content": system_prompt}]
	var max_msgs: int = int(Config.get_value("llm.history_turns", 12)) * 2
	var start: int = maxi(0, history.size() - max_msgs)
	for i in range(start, history.size()):
		messages.append(history[i])
	messages.append({"role": "user", "content": clean})

	var payload: Dictionary = {
		"model": "local",
		"messages": messages,
		"stream": true,
		"stream_options": {"include_usage": true},
		"temperature": float(Config.get_value("llm.temperature", 0.8)),
		"top_p": float(Config.get_value("llm.top_p", 0.95)),
		"max_tokens": int(Config.get_value("llm.max_tokens", 400)),
		"cache_prompt": true,
		"chat_template_kwargs": {"enable_thinking": false},
	}
	Bus.publish(Messages.BRAIN_TURN_STARTED, {"turn_id": _turn_id, "model_id": model_id})
	_meter = client.stream_chat(payload)
	_meter.delta.connect(_on_delta)
	_meter.completed.connect(_on_completed)
	return _turn_id


func cancel() -> void:
	if busy and _meter != null and _meter.exchange != null:
		_cancel_requested = true
		_meter.exchange.cancel()


# ----------------------------------------------------------------- streaming --

func _on_delta(raw_delta: String) -> void:
	_raw_text += raw_delta
	Bus.publish(Messages.BRAIN_TOKEN, {"turn_id": _turn_id, "delta": raw_delta})
	var shown: String = _filter_think(raw_delta)
	if shown != "":
		_emit_events(_parser.feed(shown))


func _emit_events(events: Array) -> void:
	for ev in events:
		if ev["type"] == "text":
			_clean_text += str(ev["text"])
			Bus.publish(Messages.BRAIN_TEXT, {"turn_id": _turn_id, "text": str(ev["text"])})
		else:
			Bus.publish(Messages.BRAIN_TAG, {
				"turn_id": _turn_id, "kind": ev["kind"], "name": ev["name"],
				"value": float(ev["value"]), "known": bool(ev["known"]),
			})


## Removes a leading <think>...</think> block if the model emits one anyway.
func _filter_think(delta_text: String) -> String:
	if _think_state == 1:
		return delta_text
	_think_buf += delta_text
	if _think_state == 0:
		var stripped: String = _think_buf.lstrip(" \n\t\r")
		if stripped.length() < 7 and "<think>".begins_with(stripped):
			return ""
		if stripped.begins_with("<think>"):
			_think_state = 2
			_think_buf = stripped.substr(7)
		else:
			_think_state = 1
			var passthrough: String = _think_buf
			_think_buf = ""
			return passthrough
	var idx: int = _think_buf.find("</think>")
	if idx >= 0:
		_think_state = 1
		var rest: String = _think_buf.substr(idx + 8).lstrip(" \n\t\r")
		_think_buf = ""
		return rest
	if _think_buf.length() > 8:
		_think_buf = _think_buf.substr(_think_buf.length() - 8)
	return ""


func _on_completed(result: Dictionary) -> void:
	# Flush anything still buffered (short replies, unterminated tags).
	if _think_state == 0 and _think_buf != "":
		_emit_events(_parser.feed(_think_buf))
		_think_buf = ""
	_emit_events(_parser.flush())
	busy = false
	var cancelled: bool = bool(result.get("cancelled", false)) or _cancel_requested
	if bool(result["ok"]) or cancelled:
		history.append({"role": "user", "content": _current_user_text})
		if _raw_text.strip_edges() != "":
			history.append({"role": "assistant", "content": _raw_text.strip_edges()})
		var done: Dictionary = {
			"turn_id": _turn_id, "text": _clean_text.strip_edges(),
			"ttft_ms": float(result["ttft_ms"]), "tokens": int(result["tokens"]),
			"tok_s": float(result["tok_s"]), "total_ms": float(result["total_ms"]),
			"finish_reason": str(result["finish_reason"]) if str(result["finish_reason"]) != "" else ("cancelled" if cancelled else "unknown"),
			"cancelled": cancelled,
		}
		if float(result["server_prompt_tok_s"]) >= 0.0:
			done["server_prompt_tok_s"] = float(result["server_prompt_tok_s"])
		if float(result["server_gen_tok_s"]) >= 0.0:
			done["server_gen_tok_s"] = float(result["server_gen_tok_s"])
		_log_metrics(done)
		Bus.publish(Messages.BRAIN_TURN_DONE, done)
		turn_finished.emit(done)
	else:
		Bus.publish(Messages.BRAIN_ERROR, {"turn_id": _turn_id, "message": str(result["error"])})
		turn_finished.emit({"turn_id": _turn_id, "error": str(result["error"])})


func _log_metrics(done: Dictionary) -> void:
	if _metrics_file == null:
		var path: String = Paths.logs_dir() + "/chat_metrics.csv"
		var is_new: bool = not FileAccess.file_exists(path)
		_metrics_file = FileAccess.open(path, FileAccess.READ_WRITE if not is_new else FileAccess.WRITE)
		if _metrics_file == null:
			return
		if is_new:
			_metrics_file.store_line("timestamp,model_id,backend,user_chars,ttft_ms,tokens,tok_s,total_ms,server_gen_tok_s,server_prompt_tok_s,finish_reason")
		else:
			_metrics_file.seek_end()
	_metrics_file.store_line("%s,%s,%s,%d,%.0f,%d,%.2f,%.0f,%.2f,%.2f,%s" % [
		Time.get_datetime_string_from_system(), model_id, backend, _current_user_text.length(),
		float(done["ttft_ms"]), int(done["tokens"]), float(done["tok_s"]), float(done["total_ms"]),
		float(done.get("server_gen_tok_s", -1.0)), float(done.get("server_prompt_tok_s", -1.0)),
		str(done["finish_reason"]),
	])
	_metrics_file.flush()
