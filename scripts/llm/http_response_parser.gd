## Incremental HTTP/1.1 response parser (status line, headers, and a body that
## is chunked, content-length, or read-until-close). Transport independent, so
## it works over a UNIX socket and over TCP, and is unit-tested.
##
## feed(bytes) returns an Array of events:
##   {"t": "headers", "status": int, "headers": Dictionary}   (header names lower-cased)
##   {"t": "body",    "data": PackedByteArray}
##   {"t": "done"}
##   {"t": "error",   "message": String}
## Call on_eof() when the connection is closed by the peer.
class_name HttpResponseParser
extends RefCounted

enum State { HEADERS, CHUNK_SIZE, CHUNK_DATA, CHUNK_CRLF, CHUNK_TRAILER, BODY_LENGTH, BODY_UNTIL_CLOSE, DONE, FAILED }

const MAX_HEADER_BYTES := 65536

var state: int = State.HEADERS
var status: int = 0
var headers: Dictionary = {}
var error_message: String = ""

var _buf: PackedByteArray = PackedByteArray()
var _remaining: int = 0
var _crlf: PackedByteArray = PackedByteArray([13, 10])
var _crlf2: PackedByteArray = PackedByteArray([13, 10, 13, 10])


func is_done() -> bool:
	return state == State.DONE


func is_failed() -> bool:
	return state == State.FAILED


func feed(data: PackedByteArray) -> Array:
	var events: Array = []
	_buf.append_array(data)
	var progress: bool = true
	while progress:
		progress = _step(events)
	return events


func on_eof() -> Array:
	var events: Array = []
	if state == State.BODY_UNTIL_CLOSE:
		state = State.DONE
		events.append({"t": "done"})
	elif state != State.DONE and state != State.FAILED:
		_fail("connection closed before the response was complete", events)
	return events


func _fail(message: String, events: Array) -> void:
	state = State.FAILED
	error_message = message
	events.append({"t": "error", "message": message})


# Index of the first occurrence of seq in _buf at or after `from`, or -1.
func _find_seq(seq: PackedByteArray, from: int = 0) -> int:
	var n: int = _buf.size()
	var m: int = seq.size()
	var i: int = from
	while i <= n - m:
		var j: int = _buf.find(seq[0], i)
		if j < 0 or j > n - m:
			return -1
		var matched: bool = true
		for k in range(1, m):
			if _buf[j + k] != seq[k]:
				matched = false
				break
		if matched:
			return j
		i = j + 1
	return -1


func _consume(count: int) -> void:
	_buf = _buf.slice(count)


# Runs one state-machine step. Returns true if more progress may be possible.
func _step(events: Array) -> bool:
	match state:
		State.HEADERS:
			var hdr_end: int = _find_seq(_crlf2)
			if hdr_end < 0:
				if _buf.size() > MAX_HEADER_BYTES:
					_fail("response headers too large", events)
				return false
			var head: String = _buf.slice(0, hdr_end).get_string_from_utf8()
			_consume(hdr_end + 4)
			var lines: PackedStringArray = head.split("\r\n")
			var parts: PackedStringArray = lines[0].split(" ", false, 2)
			if parts.size() < 2 or not parts[0].begins_with("HTTP/") or not parts[1].is_valid_int():
				_fail("malformed HTTP status line", events)
				return false
			status = parts[1].to_int()
			headers = {}
			for li in range(1, lines.size()):
				var colon: int = lines[li].find(":")
				if colon > 0:
					var key: String = lines[li].substr(0, colon).strip_edges().to_lower()
					headers[key] = lines[li].substr(colon + 1).strip_edges()
			events.append({"t": "headers", "status": status, "headers": headers.duplicate()})
			if status == 204 or status == 304 or (status >= 100 and status < 200):
				state = State.DONE
				events.append({"t": "done"})
				return false
			if str(headers.get("transfer-encoding", "")).to_lower().contains("chunked"):
				state = State.CHUNK_SIZE
			elif headers.has("content-length"):
				_remaining = str(headers["content-length"]).to_int()
				if _remaining > 0:
					state = State.BODY_LENGTH
				else:
					state = State.DONE
					events.append({"t": "done"})
					return false
			else:
				state = State.BODY_UNTIL_CLOSE
			return true
		State.CHUNK_SIZE:
			var eol: int = _find_seq(_crlf)
			if eol < 0:
				if _buf.size() > 64:
					_fail("malformed chunk size line", events)
				return false
			var size_line: String = _buf.slice(0, eol).get_string_from_ascii().split(";")[0].strip_edges()
			if not size_line.is_valid_hex_number():
				_fail("malformed chunk size '%s'" % size_line, events)
				return false
			var size: int = size_line.hex_to_int()
			_consume(eol + 2)
			if size == 0:
				state = State.CHUNK_TRAILER
			else:
				_remaining = size
				state = State.CHUNK_DATA
			return true
		State.CHUNK_DATA:
			if _buf.size() == 0:
				return false
			var take: int = mini(_remaining, _buf.size())
			events.append({"t": "body", "data": _buf.slice(0, take)})
			_consume(take)
			_remaining -= take
			if _remaining == 0:
				state = State.CHUNK_CRLF
			return true
		State.CHUNK_CRLF:
			if _buf.size() < 2:
				return false
			if _buf[0] != 13 or _buf[1] != 10:
				_fail("missing chunk terminator", events)
				return false
			_consume(2)
			state = State.CHUNK_SIZE
			return true
		State.CHUNK_TRAILER:
			var teol: int = _find_seq(_crlf)
			if teol < 0:
				return false
			_consume(teol + 2)
			if teol == 0:
				state = State.DONE
				events.append({"t": "done"})
				return false
			return true
		State.BODY_LENGTH:
			if _buf.size() == 0:
				return false
			var take2: int = mini(_remaining, _buf.size())
			events.append({"t": "body", "data": _buf.slice(0, take2)})
			_consume(take2)
			_remaining -= take2
			if _remaining == 0:
				state = State.DONE
				events.append({"t": "done"})
				return false
			return true
		State.BODY_UNTIL_CLOSE:
			if _buf.size() == 0:
				return false
			events.append({"t": "body", "data": _buf.duplicate()})
			_buf = PackedByteArray()
			return false
	return false
