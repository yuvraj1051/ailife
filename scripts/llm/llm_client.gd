## Issues HTTP requests to llama-server and polls them every frame.
class_name LlmClient
extends Node

var endpoint: LlmEndpoint = null
var idle_timeout_sec: float = 90.0

var _active: Array = []


func _process(delta: float) -> void:
	for ex in _active.duplicate():
		var e: HttpExchange = ex
		e.poll(delta)
		if e.is_finished:
			_active.erase(ex)


## Starts a request. `body` may be null (no body) or a Dictionary (sent as JSON).
func start_request(method: String, path: String, body: Variant = null) -> HttpExchange:
	var headers: Dictionary = {}
	if endpoint != null:
		headers = endpoint.auth_headers()
	var payload: PackedByteArray = PackedByteArray()
	if body is Dictionary:
		payload = JSON.stringify(body).to_utf8_buffer()
		headers["Content-Type"] = "application/json"
	var ex: HttpExchange = HttpExchange.new()
	ex.idle_timeout_sec = idle_timeout_sec
	if endpoint == null:
		ex.start(LlmTransport.new(), HttpExchange.build_request(method, path, headers, payload))
	else:
		ex.start(endpoint.make_transport(), HttpExchange.build_request(method, path, headers, payload))
	_active.append(ex)
	return ex


## Awaitable helper: returns {"ok", "status", "body", "error"} (body decoded as text).
func fetch(method: String, path: String, body: Variant = null) -> Dictionary:
	var ex: HttpExchange = start_request(method, path, body)
	ex.collect_body = true
	await ex.finished
	return {
		"ok": ex.ok,
		"status": ex.http_status,
		"body": ex.body_bytes.get_string_from_utf8(),
		"error": ex.error_text,
	}


## Starts a streaming chat completion and returns a StreamMeter already attached.
func stream_chat(payload: Dictionary) -> StreamMeter:
	var ex: HttpExchange = start_request("POST", "/v1/chat/completions", payload)
	var meter: StreamMeter = StreamMeter.new()
	meter.attach(ex)
	return meter


func cancel_all() -> void:
	for ex in _active.duplicate():
		(ex as HttpExchange).cancel()
