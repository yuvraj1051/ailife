## Abstract byte-stream transport to llama-server. Implementations:
##   UdsTransport  - UNIX domain socket (the default, no network socket is opened)
##   TcpTransport  - loopback TCP (only when net.allow_loopback_fallback = true)
class_name LlmTransport
extends RefCounted

var last_error: String = ""


## Starts connecting. Returns OK or an error code; details in last_error.
func open() -> int:
	return ERR_UNAVAILABLE


func poll() -> void:
	pass


func is_ready() -> bool:
	return false


## Sends all bytes. Returns true on success.
func send(_data: PackedByteArray) -> bool:
	return false


## Non-blocking read; returns an empty array when nothing is available.
func recv() -> PackedByteArray:
	return PackedByteArray()


## True once the peer closed the connection and all buffered data was read.
func is_closed() -> bool:
	return true


func close() -> void:
	pass


func describe() -> String:
	return "abstract"
