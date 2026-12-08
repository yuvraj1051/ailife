## Server-Sent-Events line parser: feed raw body bytes, get back the payload of
## every "data:" line. Handles LF/CRLF, a missing space after the colon, comment
## lines, and multi-byte UTF-8 characters split across network reads (it only
## decodes complete lines).
class_name SseParser
extends RefCounted

var _buf: PackedByteArray = PackedByteArray()


func reset() -> void:
	_buf = PackedByteArray()


func feed(data: PackedByteArray) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	_buf.append_array(data)
	var start: int = 0
	while true:
		var nl: int = _buf.find(10, start)
		if nl < 0:
			break
		var line: String = _buf.slice(start, nl).get_string_from_utf8()
		start = nl + 1
		if line.ends_with("\r"):
			line = line.substr(0, line.length() - 1)
		if line.begins_with("data:"):
			var value: String = line.substr(5)
			if value.begins_with(" "):
				value = value.substr(1)
			out.append(value)
	_buf = _buf.slice(start)
	return out
