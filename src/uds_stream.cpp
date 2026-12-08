// AI Companion - Milestone 1 - Godot class wrapping ailife::UdsConn.
#include "uds_stream.h"

#include "sys_core.hpp"

using namespace godot;

void AiUdsStream::_bind_methods() {
	ClassDB::bind_method(D_METHOD("connect_to_path", "path"), &AiUdsStream::connect_to_path);
	ClassDB::bind_method(D_METHOD("is_open"), &AiUdsStream::is_open);
	ClassDB::bind_method(D_METHOD("is_peer_closed"), &AiUdsStream::is_peer_closed);
	ClassDB::bind_method(D_METHOD("send_bytes", "data", "timeout_ms"), &AiUdsStream::send_bytes, DEFVAL(5000));
	ClassDB::bind_method(D_METHOD("recv_bytes", "max_bytes"), &AiUdsStream::recv_bytes, DEFVAL(65536));
	ClassDB::bind_method(D_METHOD("poll_readable", "timeout_ms"), &AiUdsStream::poll_readable, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("get_available"), &AiUdsStream::get_available);
	ClassDB::bind_method(D_METHOD("close"), &AiUdsStream::close);
	ClassDB::bind_method(D_METHOD("error_string", "code"), &AiUdsStream::error_string);
	ClassDB::bind_method(D_METHOD("get_library_dir"), &AiUdsStream::get_library_dir);
}

int AiUdsStream::connect_to_path(const String &p_path) {
	CharString utf8 = p_path.utf8();
	return conn.connect_path(std::string(utf8.get_data()));
}

bool AiUdsStream::is_open() const {
	return conn.is_open();
}

bool AiUdsStream::is_peer_closed() const {
	return conn.peer_closed();
}

int AiUdsStream::send_bytes(const PackedByteArray &p_data, int p_timeout_ms) {
	int64_t size = p_data.size();
	if (size <= 0) {
		return 0;
	}
	long long r = conn.send_all(p_data.ptr(), static_cast<size_t>(size), p_timeout_ms);
	return static_cast<int>(r);
}

PackedByteArray AiUdsStream::recv_bytes(int p_max_bytes) {
	PackedByteArray out;
	if (p_max_bytes <= 0) {
		return out;
	}
	if (p_max_bytes > (1 << 20)) {
		p_max_bytes = 1 << 20;
	}
	out.resize(p_max_bytes);
	long long r = conn.recv_some(out.ptrw(), static_cast<size_t>(p_max_bytes));
	if (r <= 0) {
		out.resize(0);
	} else {
		out.resize(static_cast<int64_t>(r));
	}
	return out;
}

int AiUdsStream::poll_readable(int p_timeout_ms) {
	return conn.poll_readable(p_timeout_ms);
}

int AiUdsStream::get_available() {
	return conn.available();
}

void AiUdsStream::close() {
	conn.close();
}

String AiUdsStream::error_string(int p_code) const {
	return String::utf8(ailife::UdsConn::error_string(p_code).c_str());
}

String AiUdsStream::get_library_dir() const {
	String path = String::utf8(ailife::library_path().c_str());
	path = path.replace("\\", "/");
	return path.get_base_dir();
}
