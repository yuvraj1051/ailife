## UNIX-domain-socket transport implemented by the native AiUdsStream class
## (GDExtension). The class is instantiated dynamically so this script parses
## even when the extension binary is missing.
class_name UdsTransport
extends LlmTransport

var _path: String = ""
var _stream = null


func _init(p_path: String = "") -> void:
	_path = p_path


static func is_available() -> bool:
	return ClassDB.class_exists("AiUdsStream")


func open() -> int:
	if not is_available():
		last_error = "native extension 'AiUdsStream' is not loaded (build/install the GDExtension, see README)"
		return ERR_UNAVAILABLE
	_stream = ClassDB.instantiate("AiUdsStream")
	var code: int = _stream.connect_to_path(_path)
	if code != 0:
		last_error = "cannot connect to %s: %s" % [_path, _stream.error_string(code)]
		_stream = null
		return FAILED
	return OK


func is_ready() -> bool:
	return _stream != null and _stream.is_open()


func send(data: PackedByteArray) -> bool:
	if _stream == null:
		return false
	var sent: int = _stream.send_bytes(data, 5000)
	return sent == data.size()


func recv() -> PackedByteArray:
	if _stream == null:
		return PackedByteArray()
	return _stream.recv_bytes(65536)


func is_closed() -> bool:
	return _stream == null or _stream.is_peer_closed()


func close() -> void:
	if _stream != null:
		_stream.close()
		_stream = null


func describe() -> String:
	return "uds:" + _path
