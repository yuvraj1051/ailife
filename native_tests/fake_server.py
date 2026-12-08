#!/usr/bin/env python3
"""Fake llama-server for testing the native UDS client.

Listens on an AF_UNIX path and, per connection, behaves according to the first
line it receives:
  ECHO <text>\n        -> replies with the same text
  BIG <n>\n            -> streams n bytes (pattern) then closes
  CLOSE\n              -> closes immediately
"""
import os
import socket
import sys
import threading


def handle(conn):
    try:
        data = b""
        while b"\n" not in data:
            chunk = conn.recv(4096)
            if not chunk:
                return
            data += chunk
        line = data.split(b"\n", 1)[0].decode()
        if line.startswith("ECHO "):
            conn.sendall(line[5:].encode())
        elif line.startswith("BIG "):
            n = int(line[4:])
            sent = 0
            block = bytes((i % 251) for i in range(65536))
            while sent < n:
                part = block[: min(len(block), n - sent)]
                conn.sendall(part)
                sent += len(part)
        elif line == "CLOSE":
            pass
    finally:
        conn.close()


def main():
    path = sys.argv[1]
    if os.path.exists(path):
        os.unlink(path)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(path)
    srv.listen(8)
    print("READY", flush=True)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()
