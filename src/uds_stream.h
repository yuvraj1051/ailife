// AI Companion - Milestone 1 - Godot class wrapping ailife::UdsConn.
// GDScript usage (always instantiate dynamically so the project still parses
// when the native extension is not installed):
//     var s = ClassDB.instantiate("AiUdsStream")
//     var err = s.connect_to_path("/path/to/llama.sock")
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include "uds_core.hpp"

namespace godot {

class AiUdsStream : public RefCounted {
	GDCLASS(AiUdsStream, RefCounted)

	ailife::UdsConn conn;

protected:
	static void _bind_methods();

public:
	// Returns 0 on success, or a positive error code (see error_string()).
	int connect_to_path(const String &p_path);
	bool is_open() const;
	bool is_peer_closed() const;
	// Returns bytes sent or -1.
	int send_bytes(const PackedByteArray &p_data, int p_timeout_ms = 5000);
	// Non-blocking. Empty array when nothing is available.
	PackedByteArray recv_bytes(int p_max_bytes = 65536);
	// 1 = readable (data or EOF), 0 = timeout, -1 = error.
	int poll_readable(int p_timeout_ms = 0);
	int get_available();
	void close();
	String error_string(int p_code) const;
	// Directory containing this extension's binary (on Android: the native library dir).
	String get_library_dir() const;
};

} // namespace godot
