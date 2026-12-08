## Turns one streaming /v1/chat/completions HttpExchange into text deltas plus
## timing metrics (time-to-first-token, tokens/s). Used by both the chat session
## and the benchmark so they measure exactly the same thing.
class_name StreamMeter
extends RefCounted

signal delta(text: String)
signal completed(result: Dictionary)

var exchange: HttpExchange = null

var _sse: SseParser = SseParser.new()
var _http_status: int = 0
var _error_body: PackedByteArray = PackedByteArray()
var _t_start_us: int = 0
var _t_first_us: int = 0
var _t_last_us: int = 0
var _delta_count: int = 0
var _usage_tokens: int = -1
var _finish_reason: String = ""
var _server_prompt_tps: float = -1.0
var _server_gen_tps: float = -1.0
var _text: String = ""


func attach(ex: HttpExchange) -> void:
	exchange = ex
	_t_start_us = Time.get_ticks_usec()
	ex.headers_received.connect(_on_headers)
	ex.body_received.connect(_on_body)
	ex.finished.connect(_on_finished)


func _on_headers(status_code: int, _headers: Dictionary) -> void:
	_http_status = status_code


func _on_body(data: PackedByteArray) -> void:
	if _http_status != 200:
		_error_body.append_array(data)
		return
	for line in _sse.feed(data):
		_on_data_line(line)


func _on_data_line(line: String) -> void:
	if line == "[DONE]" or line.strip_edges() == "":
		return
	var parsed: Variant = JSON.parse_string(line)
	if not (parsed is Dictionary):
		return
	var j: Dictionary = parsed
	if j.has("usage") and j["usage"] is Dictionary:
		var u: Dictionary = j["usage"]
		if u.has("completion_tokens"):
			_usage_tokens = int(u["completion_tokens"])
	if j.has("timings") and j["timings"] is Dictionary:
		var t: Dictionary = j["timings"]
		if t.has("prompt_per_second"):
			_server_prompt_tps = float(t["prompt_per_second"])
		if t.has("predicted_per_second"):
			_server_gen_tps = float(t["predicted_per_second"])
	if j.has("choices") and j["choices"] is Array and (j["choices"] as Array).size() > 0:
		var choice: Variant = (j["choices"] as Array)[0]
		if choice is Dictionary:
			var c: Dictionary = choice
			if c.has("delta") and c["delta"] is Dictionary:
				var d: Dictionary = c["delta"]
				var content: Variant = d.get("content", null)
				if content is String and content != "":
					var now: int = Time.get_ticks_usec()
					if _t_first_us == 0:
						_t_first_us = now
					_t_last_us = now
					_delta_count += 1
					_text += content
					delta.emit(content)
			var fr: Variant = c.get("finish_reason", null)
			if fr is String and fr != "":
				_finish_reason = fr


func _on_finished(success: bool, error_text: String) -> void:
	var now: int = Time.get_ticks_usec()
	var result: Dictionary = {}
	var good: bool = success and _http_status == 200
	var message: String = error_text
	if _http_status != 200 and _http_status != 0:
		message = "HTTP %d" % _http_status
		var body_text: String = _error_body.get_string_from_utf8()
		var parsed: Variant = JSON.parse_string(body_text)
		if parsed is Dictionary and (parsed as Dictionary).has("error"):
			var err: Variant = (parsed as Dictionary)["error"]
			if err is Dictionary and (err as Dictionary).has("message"):
				message += ": " + str((err as Dictionary)["message"])
		elif body_text != "":
			message += ": " + body_text.left(200)
	var tokens: int = _usage_tokens if _usage_tokens >= 0 else _delta_count
	var ttft_ms: float = -1.0
	if _t_first_us > 0:
		ttft_ms = float(_t_first_us - _t_start_us) / 1000.0
	var tok_s: float = 0.0
	if _delta_count > 1 and _t_last_us > _t_first_us:
		tok_s = float(_delta_count - 1) / (float(_t_last_us - _t_first_us) / 1000000.0)
	result = {
		"ok": good,
		"error": message if not good else "",
		"cancelled": exchange != null and exchange.cancelled,
		"http_status": _http_status,
		"text": _text,
		"tokens": tokens,
		"ttft_ms": ttft_ms,
		"tok_s": tok_s,
		"total_ms": float(now - _t_start_us) / 1000.0,
		"finish_reason": _finish_reason,
		"server_prompt_tok_s": _server_prompt_tps,
		"server_gen_tok_s": _server_gen_tps,
	}
	completed.emit(result)
