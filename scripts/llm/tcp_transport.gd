## Loopback TCP transport. NOT air-gapped by design (it opens a local TCP
## socket), so it is used only when the user explicitly sets
## net.allow_loopback_fallback = true (for example, before the native
## extension has been built).
class_name TcpTransport
extends LlmTransport

var _host: String = "127.0.0.1"
var _port: int = 0
var _peer: StreamPeerTCP = null


func _init(p_host: String = "127.0.0.1", p_port: int = 0) -> void:
	_host = p_host
	_port = p_port


func open() -> int:
	_peer = StreamPeerTCP.new()
	var err: int = _peer.connect_to_host(_host, _port)
	if err != OK:
		last_error = "cannot start TCP connect to %s:%d (error %d)" % [_host, _port, err]
		_peer = null
	return err


func poll() -> void:
	if _peer != null:
		_peer.poll()


func is_ready() -> bool:
	if _peer == null:
		return false
	_peer.poll()
	return _peer.get_status() == StreamPeerTCP.STATUS_CONNECTED


func send(data: PackedByteArray) -> bool:
	if _peer == null:
		return false
	return _peer.put_data(data) == OK


func recv() -> PackedByteArray:
	if _peer == null:
		return PackedByteArray()
	_peer.poll()
	var n: int = _peer.get_available_bytes()
	if n <= 0:
		return PackedByteArray()
	var result: Array = _peer.get_partial_data(mini(n, 65536))
	if result[0] != OK:
		return PackedByteArray()
	return result[1]


func is_closed() -> bool:
	if _peer == null:
		return true
	_peer.poll()
	var st: int = _peer.get_status()
	if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
		return _peer.get_available_bytes() <= 0
	return false


func close() -> void:
	if _peer != null:
		_peer.disconnect_from_host()
		_peer = null


func describe() -> String:
	return "tcp:%s:%d" % [_host, _port]
