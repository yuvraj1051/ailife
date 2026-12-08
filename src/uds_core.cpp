// AI Companion - Milestone 1 - AF_UNIX client implementation (Windows + POSIX).
#include "uds_core.hpp"

#include <cstring>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
// Windows 10 (1803+) supports AF_UNIX. We declare sockaddr_un ourselves so we do
// not depend on <afunix.h> being present in the SDK/toolchain.
struct ailife_sockaddr_un {
	unsigned short sun_family;
	char sun_path[108];
};
typedef SOCKET sock_t;
static const sock_t INVALID_SOCK_VALUE = INVALID_SOCKET;
#else
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
typedef int sock_t;
static const sock_t INVALID_SOCK_VALUE = -1;
typedef struct sockaddr_un ailife_sockaddr_un;
#endif

namespace ailife {

namespace {

#ifdef _WIN32
int last_sock_error() { return WSAGetLastError(); }
bool is_would_block(int e) { return e == WSAEWOULDBLOCK; }
bool is_interrupted(int e) { return e == WSAEINTR; }
void close_sock(sock_t s) { closesocket(s); }
bool ensure_winsock() {
	static bool ok = []() {
		WSADATA data;
		return WSAStartup(MAKEWORD(2, 2), &data) == 0;
	}();
	return ok;
}
bool set_nonblocking(sock_t s) {
	u_long mode = 1;
	return ioctlsocket(s, FIONBIO, &mode) == 0;
}
#else
int last_sock_error() { return errno; }
bool is_would_block(int e) { return e == EAGAIN || e == EWOULDBLOCK; }
bool is_interrupted(int e) { return e == EINTR; }
void close_sock(sock_t s) { ::close(s); }
bool ensure_winsock() { return true; }
bool set_nonblocking(sock_t s) {
	int flags = fcntl(s, F_GETFL, 0);
	if (flags < 0) {
		return false;
	}
	return fcntl(s, F_SETFL, flags | O_NONBLOCK) == 0;
}
#endif

// Waits for the socket to become readable (want_write == false) or writable.
// Returns 1 ready, 0 timeout, -1 error.
int wait_socket(sock_t s, bool want_write, int timeout_ms) {
#ifdef _WIN32
	WSAPOLLFD pfd;
	pfd.fd = s;
	pfd.events = want_write ? POLLWRNORM : POLLRDNORM;
	pfd.revents = 0;
	int r = WSAPoll(&pfd, 1, timeout_ms);
	if (r > 0) {
		return 1;
	}
	return r == 0 ? 0 : -1;
#else
	struct pollfd pfd;
	pfd.fd = s;
	pfd.events = want_write ? POLLOUT : POLLIN;
	pfd.revents = 0;
	int r;
	do {
		r = poll(&pfd, 1, timeout_ms);
	} while (r < 0 && errno == EINTR);
	if (r > 0) {
		return 1;
	}
	return r == 0 ? 0 : -1;
#endif
}

} // namespace

struct UdsConn::Impl {
	sock_t sock = INVALID_SOCK_VALUE;
};

UdsConn::UdsConn() :
		impl_(new Impl()) {}

UdsConn::~UdsConn() {
	close();
	delete impl_;
}

bool UdsConn::is_open() const {
	return impl_->sock != INVALID_SOCK_VALUE;
}

bool UdsConn::peer_closed() const {
	return peer_closed_;
}

int UdsConn::connect_path(const std::string &utf8_path) {
	if (impl_->sock != INVALID_SOCK_VALUE) {
		return ERR_ALREADY_OPEN;
	}
	if (utf8_path.empty()) {
		return ERR_PATH_EMPTY;
	}
	ailife_sockaddr_un addr;
	std::memset(&addr, 0, sizeof(addr));
	if (utf8_path.size() >= sizeof(addr.sun_path)) {
		return ERR_PATH_TOO_LONG;
	}
	if (!ensure_winsock()) {
		return ERR_SOCKET_CREATE;
	}
	sock_t s = ::socket(AF_UNIX, SOCK_STREAM, 0);
	if (s == INVALID_SOCK_VALUE) {
		int e = last_sock_error();
		return e != 0 ? e : ERR_SOCKET_CREATE;
	}
	addr.sun_family = AF_UNIX;
	std::memcpy(addr.sun_path, utf8_path.c_str(), utf8_path.size());
	int r = ::connect(s, reinterpret_cast<const sockaddr *>(&addr), sizeof(addr));
	if (r != 0) {
		int e = last_sock_error();
		close_sock(s);
		return e != 0 ? e : ERR_SOCKET_CREATE;
	}
	if (!set_nonblocking(s)) {
		int e = last_sock_error();
		close_sock(s);
		return e != 0 ? e : ERR_SOCKET_CREATE;
	}
	impl_->sock = s;
	peer_closed_ = false;
	return 0;
}

long long UdsConn::send_all(const uint8_t *data, size_t n, int timeout_ms) {
	if (impl_->sock == INVALID_SOCK_VALUE) {
		return -1;
	}
	size_t sent = 0;
	while (sent < n) {
#ifdef _WIN32
		int w = ::send(impl_->sock, reinterpret_cast<const char *>(data + sent), static_cast<int>(n - sent), 0);
#else
		int flags = 0;
#ifdef MSG_NOSIGNAL
		flags |= MSG_NOSIGNAL;
#endif
		ssize_t w = ::send(impl_->sock, data + sent, n - sent, flags);
#endif
		if (w > 0) {
			sent += static_cast<size_t>(w);
			continue;
		}
		int e = last_sock_error();
		if (w < 0 && (is_would_block(e) || is_interrupted(e))) {
			if (wait_socket(impl_->sock, true, timeout_ms) <= 0) {
				return -1; // timeout or error while waiting
			}
			continue;
		}
		peer_closed_ = true;
		return -1;
	}
	return static_cast<long long>(sent);
}

long long UdsConn::recv_some(uint8_t *buf, size_t max_bytes) {
	if (impl_->sock == INVALID_SOCK_VALUE || max_bytes == 0) {
		return -1;
	}
#ifdef _WIN32
	int r = ::recv(impl_->sock, reinterpret_cast<char *>(buf), static_cast<int>(max_bytes), 0);
#else
	ssize_t r = ::recv(impl_->sock, buf, max_bytes, 0);
#endif
	if (r > 0) {
		return static_cast<long long>(r);
	}
	if (r == 0) {
		peer_closed_ = true;
		return 0;
	}
	int e = last_sock_error();
	if (is_would_block(e) || is_interrupted(e)) {
		return 0;
	}
	peer_closed_ = true;
	return -1;
}

int UdsConn::poll_readable(int timeout_ms) {
	if (impl_->sock == INVALID_SOCK_VALUE) {
		return -1;
	}
	return wait_socket(impl_->sock, false, timeout_ms);
}

int UdsConn::available() {
	if (impl_->sock == INVALID_SOCK_VALUE) {
		return -1;
	}
#ifdef _WIN32
	u_long n = 0;
	if (ioctlsocket(impl_->sock, FIONREAD, &n) != 0) {
		return -1;
	}
	return static_cast<int>(n);
#else
	int n = 0;
	if (ioctl(impl_->sock, FIONREAD, &n) != 0) {
		return -1;
	}
	return n;
#endif
}

void UdsConn::close() {
	if (impl_->sock != INVALID_SOCK_VALUE) {
		close_sock(impl_->sock);
		impl_->sock = INVALID_SOCK_VALUE;
	}
}

std::string UdsConn::error_string(int code) {
	switch (code) {
		case 0:
			return "ok";
		case ERR_PATH_EMPTY:
			return "socket path is empty";
		case ERR_PATH_TOO_LONG:
			return "socket path is too long (limit is 107 bytes)";
		case ERR_SOCKET_CREATE:
			return "could not create an AF_UNIX socket (is AF_UNIX supported on this OS?)";
		case ERR_ALREADY_OPEN:
			return "connection already open";
		case ERR_NOT_OPEN:
			return "connection not open";
		default:
			break;
	}
#ifdef _WIN32
	return "winsock error " + std::to_string(code);
#else
	return std::string(std::strerror(code)) + " (errno " + std::to_string(code) + ")";
#endif
}

} // namespace ailife
