## Describes where llama-server listens and creates transports to it.
class_name LlmEndpoint
extends RefCounted

var kind: String = "uds"      # "uds" | "tcp"
var path: String = ""         # socket path (uds)
var host: String = "127.0.0.1"
var port: int = 0
var api_key: String = ""      # only used for tcp loopback


static func uds(p_path: String) -> LlmEndpoint:
	var e: LlmEndpoint = LlmEndpoint.new()
	e.kind = "uds"
	e.path = p_path
	return e


static func tcp(p_port: int, p_key: String) -> LlmEndpoint:
	var e: LlmEndpoint = LlmEndpoint.new()
	e.kind = "tcp"
	e.port = p_port
	e.api_key = p_key
	return e


func make_transport() -> LlmTransport:
	if kind == "uds":
		return UdsTransport.new(path)
	return TcpTransport.new(host, port)


func auth_headers() -> Dictionary:
	if api_key != "":
		return {"Authorization": "Bearer " + api_key}
	return {}


func describe() -> String:
	if kind == "uds":
		return "unix socket " + path
	return "loopback tcp %s:%d (NOT air-gapped)" % [host, port]
