## Streaming parser for the inline LLM tags  [kind:name]  /  [kind:name|value].
##
## Feed it raw text deltas as they arrive from the LLM; it returns an Array of
## events, in order:
##     {"type": "text", "text": String}
##     {"type": "tag",  "kind": String, "name": String, "value": float, "known": bool}
## A tag may be split across several deltas. Bracketed text that is not a
## well-formed tag (e.g. "[1]", "[note]", "[EMO:warm]") is passed through as text.
class_name TagParser
extends RefCounted

const KINDS := ["emo", "g", "nv", "gaze"]
const MAX_TAG_LEN := 40

var _buf: String = ""
var _re: RegEx = null
## Optional vocabulary {kind: [names]} used to set the "known" flag. Empty = all known.
var vocab: Dictionary = {}


func _init(p_vocab: Dictionary = {}) -> void:
	vocab = p_vocab
	_re = RegEx.new()
	_re.compile("^\\[([a-z]{1,8}):([a-z0-9_]{1,24})(?:\\|([0-9]*\\.?[0-9]+))?\\]$")


func reset() -> void:
	_buf = ""


## Consumes a delta and returns the resulting events.
func feed(chunk: String) -> Array:
	var out: Array = []
	for i in range(chunk.length()):
		var ch: String = chunk[i]
		if _buf != "":
			_buf += ch
			if ch == "]":
				if not _resolve(_buf, out):
					_add_text(_buf, out)
				_buf = ""
			elif ch == "[":
				# A new '[' restarts tag detection; what came before is plain text.
				_add_text(_buf.substr(0, _buf.length() - 1), out)
				_buf = "["
			elif _buf.length() > MAX_TAG_LEN or ch == "\n" or ch == "\r" or ch == " " or ch == "\t":
				_add_text(_buf, out)
				_buf = ""
		elif ch == "[":
			_buf = "["
		else:
			_add_text(ch, out)
	return out


## Call at the end of the stream: pending partial tag text is emitted as text.
func flush() -> Array:
	var out: Array = []
	if _buf != "":
		_add_text(_buf, out)
		_buf = ""
	return out


func _add_text(s: String, out: Array) -> void:
	if s == "":
		return
	if out.size() > 0 and out[out.size() - 1]["type"] == "text":
		out[out.size() - 1]["text"] = str(out[out.size() - 1]["text"]) + s
	else:
		out.append({"type": "text", "text": s})


func _resolve(candidate: String, out: Array) -> bool:
	var m: RegExMatch = _re.search(candidate)
	if m == null:
		return false
	var kind: String = m.get_string(1)
	if not KINDS.has(kind):
		return false
	var tag_name: String = m.get_string(2)
	var value: float = 1.0
	var raw_value: String = m.get_string(3)
	if raw_value != "":
		value = clampf(raw_value.to_float(), 0.0, 1.0)
	var known: bool = true
	if not vocab.is_empty():
		known = vocab.has(kind) and (vocab[kind] as Array).has(tag_name)
	out.append({"type": "tag", "kind": kind, "name": tag_name, "value": value, "known": known})
	return true
