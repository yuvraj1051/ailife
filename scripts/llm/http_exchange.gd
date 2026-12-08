## One HTTP request/response over an LlmTransport, driven by poll(delta).
## Failures are reported through the `finished` signal on the next poll so the
## caller always has time to connect to the signals first.
class_name HttpExchange
extends RefCounted

signal headers_received(http_status: int, headers: Dictionary)
signal body_received(data: PackedByteArray)
signal finished(success: bool, error_text: String)

const CONNECT_TIMEOUT_SEC := 5.0

var transport: LlmTransport = null
var parser: HttpResponseParser = HttpResponseParser.new()
var idle_timeout_sec: float = 90.0
var collect_body: bool = false
var body_bytes: PackedByteArray = PackedByteArray()
var http_status: int = 0
var is_finished: bool = false
var ok: bool = false
var error_text: String = ""
var cancelled: bool = false

var _request: PackedByteArray = PackedByteArray()
var _sent: bool = false
var _idle: float = 0.0
var _pending_failure: String = ""


static func build_request(method: String, path: String, headers: Dictionary, body: PackedByteArray) -> PackedByteArray:
	var head: String = "%s %s HTTP/1.1\r\nHost: localhost\r\n" % [method, path]
	for k in headers.keys():
		head += "%s: %s\r\n" % [k, str(headers[k])]
	head += "Content-Length: %d\r\nConnection: close\r\n\r\n" % body.size()
	var out: PackedByteArray = head.to_utf8_buffer()
	out.append_array(body)
	return out


func start(p_transport: LlmTransport, request: PackedByteArray) -> void:
	transport = p_transport
	_request = request
	var err: int = transport.open()
	if err != OK:
		_pending_failure = transport.last_error if transport.last_error != "" else "transport open failed"


func cancel() -> void:
	if is_finished:
		return
	cancelled = true
	_finish(false, "cancelled")


func poll(delta: float) -> void:
	if is_finished:
		return
	if _pending_failure != "":
		_finish(false, _pending_failure)
		return
	transport.poll()
	if not _sent:
		if transport.is_ready():
			if not transport.send(_request):
				_finish(false, "failed to send request to " + transport.describe())
				return
			_sent = true
			_idle = 0.0
		else:
			_idle += delta
			if _idle > CONNECT_TIMEOUT_SEC:
				_finish(false, "timed out connecting to " + transport.describe())
		return
	var got_any: bool = false
	var guard: int = 0
	var chunk: PackedByteArray = transport.recv()
	while chunk.size() > 0 and guard < 64:
		got_any = true
		_apply(parser.feed(chunk))
		if is_finished:
			return
		chunk = transport.recv()
		guard += 1
	if got_any:
		_idle = 0.0
		return
	if transport.is_closed():
		_apply(parser.on_eof())
		if not is_finished:
			_finish(false, "connection closed unexpectedly")
		return
	_idle += delta
	if _idle > idle_timeout_sec:
		_finish(false, "no data from llama-server for %.0f s" % idle_timeout_sec)


func _apply(events: Array) -> void:
	for ev in events:
		if is_finished:
			return
		match ev["t"]:
			"headers":
				http_status = int(ev["status"])
				headers_received.emit(http_status, ev["headers"])
			"body":
				if collect_body:
					body_bytes.append_array(ev["data"])
				body_received.emit(ev["data"])
			"done":
				_finish(true, "")
			"error":
				_finish(false, str(ev["message"]))


func _finish(success: bool, message: String) -> void:
	if is_finished:
		return
	is_finished = true
	ok = success
	error_text = message
	if transport != null:
		transport.close()
	finished.emit(success, message)
