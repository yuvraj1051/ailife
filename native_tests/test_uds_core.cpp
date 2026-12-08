// Standalone test for src/uds_core.* and src/sys_core.* (no Godot needed).
// Usage: test_uds_core <socket_path>   (a fake_server.py must be listening)
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#include "../src/sys_core.hpp"
#include "../src/uds_core.hpp"

static int failures = 0;
#define CHECK(cond, msg)                                           \
	do {                                                           \
		if (!(cond)) {                                             \
			std::printf("FAIL: %s (line %d)\n", msg, __LINE__);    \
			failures++;                                            \
		} else {                                                   \
			std::printf("ok:   %s\n", msg);                        \
		}                                                          \
	} while (0)

static std::string read_until_closed(ailife::UdsConn &c, int timeout_ms, size_t *total_out = nullptr) {
	std::string out;
	std::vector<uint8_t> buf(65536);
	auto start = std::chrono::steady_clock::now();
	size_t total = 0;
	while (true) {
		long long r = c.recv_some(buf.data(), buf.size());
		if (r > 0) {
			total += (size_t)r;
			if (out.size() < 1024) {
				out.append((char *)buf.data(), (size_t)std::min<long long>(r, 1024));
			}
			continue;
		}
		if (c.peer_closed()) {
			break;
		}
		c.poll_readable(50);
		auto el = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - start).count();
		if (el > timeout_ms) {
			break;
		}
	}
	if (total_out) {
		*total_out = total;
	}
	return out;
}

int main(int argc, char **argv) {
	if (argc < 2) {
		std::printf("usage: %s <socket_path>\n", argv[0]);
		return 2;
	}
	std::string path = argv[1];

	// 1. Echo round trip.
	{
		ailife::UdsConn c;
		CHECK(c.connect_path(path) == 0, "connect to fake server");
		CHECK(c.is_open(), "is_open after connect");
		const char *msg = "ECHO hello-llama\n";
		CHECK(c.send_all((const uint8_t *)msg, std::strlen(msg), 2000) == (long long)std::strlen(msg), "send_all returns full length");
		CHECK(c.poll_readable(2000) == 1, "poll_readable becomes readable");
		std::string got = read_until_closed(c, 2000);
		CHECK(got == "hello-llama", "echo payload matches");
		CHECK(c.peer_closed(), "peer_closed detected after server closes");
	}

	// 2. Large streamed payload (5 MiB) arrives completely.
	{
		ailife::UdsConn c;
		CHECK(c.connect_path(path) == 0, "connect for big stream");
		const char *msg = "BIG 5242880\n";
		c.send_all((const uint8_t *)msg, std::strlen(msg), 2000);
		size_t total = 0;
		read_until_closed(c, 10000, &total);
		CHECK(total == 5242880, "5 MiB received completely");
	}

	// 3. Immediate close is detected, no hang.
	{
		ailife::UdsConn c;
		CHECK(c.connect_path(path) == 0, "connect for close test");
		const char *msg = "CLOSE\n";
		c.send_all((const uint8_t *)msg, std::strlen(msg), 2000);
		read_until_closed(c, 3000);
		CHECK(c.peer_closed(), "peer_closed after immediate server close");
	}

	// 4. Error handling.
	{
		ailife::UdsConn c;
		CHECK(c.connect_path("") == ailife::ERR_PATH_EMPTY, "empty path rejected");
		std::string too_long(200, 'a');
		CHECK(c.connect_path(too_long) == ailife::ERR_PATH_TOO_LONG, "too-long path rejected");
		CHECK(c.connect_path("/nonexistent/dir/none.sock") != 0, "missing socket returns error");
		CHECK(!c.is_open(), "not open after failed connect");
		uint8_t b[4];
		CHECK(c.recv_some(b, 4) == -1, "recv on closed handle returns -1");
		CHECK(!ailife::UdsConn::error_string(ailife::ERR_PATH_TOO_LONG).empty(), "error_string works");
	}

	// 5. Non-blocking recv returns 0 (not -1) when nothing is available yet.
	{
		ailife::UdsConn c;
		CHECK(c.connect_path(path) == 0, "connect for non-blocking test");
		uint8_t b[16];
		CHECK(c.recv_some(b, 16) == 0, "recv_some returns 0 when no data yet");
		CHECK(!c.peer_closed(), "not closed while idle");
		c.close();
		CHECK(!c.is_open(), "closed after close()");
	}

	// 6. sys_core helpers.
	{
		uint64_t rss = 0, peak = 0;
		CHECK(ailife::process_memory(0, rss, peak), "process_memory(self) ok");
		CHECK(rss > 0 && peak >= rss, "rss > 0 and peak >= rss");
		CHECK(!ailife::process_memory(999999999, rss, peak), "process_memory(bad pid) fails");
		CHECK(!ailife::library_path().empty(), "library_path non-empty");
	}

	std::printf("\n%s (%d failure(s))\n", failures == 0 ? "ALL NATIVE TESTS PASSED" : "NATIVE TESTS FAILED", failures);
	return failures == 0 ? 0 : 1;
}
