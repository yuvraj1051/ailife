// AI Companion - Milestone 1
// Pure C++ AF_UNIX (UNIX domain socket) stream client.
// No Godot dependency: this file is compiled both into the GDExtension and into
// native_tests/test_uds_core.cpp so the socket logic can be tested on its own.
//
// Why this exists: Godot has no UNIX-domain-socket client, and llama-server can
// listen on a .sock path (so the app never opens a TCP/UDP socket).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace ailife {

// Custom error codes (positive numbers so they can be returned as "error != 0").
constexpr int ERR_PATH_EMPTY = 100001;
constexpr int ERR_PATH_TOO_LONG = 100002;
constexpr int ERR_SOCKET_CREATE = 100003;
constexpr int ERR_ALREADY_OPEN = 100004;
constexpr int ERR_NOT_OPEN = 100005;

class UdsConn {
public:
	UdsConn();
	~UdsConn();
	UdsConn(const UdsConn &) = delete;
	UdsConn &operator=(const UdsConn &) = delete;

	// Connects (blocking, but connect() on a local socket returns immediately).
	// Returns 0 on success, otherwise a positive error code (errno / WSA error / ERR_*).
	int connect_path(const std::string &utf8_path);

	bool is_open() const;
	bool peer_closed() const;

	// Sends all bytes, waiting up to timeout_ms for the socket to become writable.
	// Returns the number of bytes sent (== n) or -1 on error/timeout.
	long long send_all(const uint8_t *data, size_t n, int timeout_ms);

	// Non-blocking receive. Returns >0 bytes read, 0 if nothing available right now
	// (or the peer closed: check peer_closed()), -1 on a hard error.
	long long recv_some(uint8_t *buf, size_t max_bytes);

	// Waits until data (or EOF) can be read. 1 = readable, 0 = timeout, -1 = error.
	int poll_readable(int timeout_ms);

	// Bytes that can be read right now without blocking (best effort, -1 on error).
	int available();

	void close();

	static std::string error_string(int code);

private:
	struct Impl;
	Impl *impl_;
	bool peer_closed_ = false;
};

} // namespace ailife
