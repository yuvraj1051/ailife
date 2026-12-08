#!/usr/bin/env bash
# Builds and runs the native (non-Godot) tests on Linux/macOS. Needs g++ and python3.
set -euo pipefail
cd "$(dirname "$0")"
SOCK="$(mktemp -u /tmp/ailife_test_XXXXXX.sock)"
g++ -std=c++17 -O1 -Wall -Wextra -o test_uds_core test_uds_core.cpp ../src/uds_core.cpp ../src/sys_core.cpp -ldl -pthread
python3 fake_server.py "$SOCK" > server.log 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null || true; rm -f "$SOCK" test_uds_core server.log' EXIT
for i in $(seq 1 50); do grep -q READY server.log 2>/dev/null && break; sleep 0.1; done
./test_uds_core "$SOCK"
