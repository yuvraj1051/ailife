"""Prototype of HttpResponseParser + SseParser (mirrors scripts/llm/http_lite.gd & sse_parser.gd)."""
import json, random

H, CSIZE, CDATA, CCRLF, CTRAIL, LEN, UNTIL, DONE, FAIL = range(9)


class HttpResponseParser:
    def __init__(self):
        self.state = H
        self.buf = bytearray()
        self.status = 0
        self.headers = {}
        self.remaining = 0
        self.error = ""

    def feed(self, data):
        ev = []
        self.buf += data
        while True:
            if self.state == H:
                i = self.buf.find(b"\r\n\r\n")
                if i < 0:
                    if len(self.buf) > 65536:
                        self.state = FAIL; self.error = "headers too large"; ev.append(("error", self.error))
                    break
                head = bytes(self.buf[:i]).decode("utf-8", "replace")
                del self.buf[: i + 4]
                lines = head.split("\r\n")
                parts = lines[0].split(" ", 2)
                if len(parts) < 2 or not parts[0].startswith("HTTP/") or not parts[1].isdigit():
                    self.state = FAIL; self.error = "bad status line"; ev.append(("error", self.error)); break
                self.status = int(parts[1])
                self.headers = {}
                for ln in lines[1:]:
                    k, sep, v = ln.partition(":")
                    if sep:
                        self.headers[k.strip().lower()] = v.strip()
                ev.append(("headers", self.status, dict(self.headers)))
                if self.status in (204, 304) or 100 <= self.status < 200:
                    self.state = DONE; ev.append(("done",)); break
                if "chunked" in self.headers.get("transfer-encoding", "").lower():
                    self.state = CSIZE
                elif "content-length" in self.headers:
                    self.remaining = int(self.headers["content-length"])
                    self.state = LEN if self.remaining > 0 else DONE
                    if self.state == DONE:
                        ev.append(("done",)); break
                else:
                    self.state = UNTIL
            elif self.state == CSIZE:
                i = self.buf.find(b"\r\n")
                if i < 0:
                    if len(self.buf) > 64:
                        self.state = FAIL; self.error = "bad chunk size"; ev.append(("error", self.error))
                    break
                line = bytes(self.buf[:i]).decode("ascii", "replace").split(";")[0].strip()
                try:
                    size = int(line, 16)
                except ValueError:
                    self.state = FAIL; self.error = "bad chunk size"; ev.append(("error", self.error)); break
                del self.buf[: i + 2]
                if size == 0:
                    self.state = CTRAIL
                else:
                    self.remaining = size
                    self.state = CDATA
            elif self.state == CDATA:
                if not self.buf:
                    break
                n = min(self.remaining, len(self.buf))
                ev.append(("body", bytes(self.buf[:n])))
                del self.buf[:n]
                self.remaining -= n
                if self.remaining == 0:
                    self.state = CCRLF
            elif self.state == CCRLF:
                if len(self.buf) < 2:
                    break
                if bytes(self.buf[:2]) != b"\r\n":
                    self.state = FAIL; self.error = "missing chunk terminator"; ev.append(("error", self.error)); break
                del self.buf[:2]
                self.state = CSIZE
            elif self.state == CTRAIL:
                # trailers end with an empty line
                i = self.buf.find(b"\r\n")
                if i < 0:
                    break
                line = bytes(self.buf[:i])
                del self.buf[: i + 2]
                if len(line) == 0:
                    self.state = DONE; ev.append(("done",)); break
            elif self.state == LEN:
                if not self.buf:
                    break
                n = min(self.remaining, len(self.buf))
                ev.append(("body", bytes(self.buf[:n])))
                del self.buf[:n]
                self.remaining -= n
                if self.remaining == 0:
                    self.state = DONE; ev.append(("done",)); break
            elif self.state == UNTIL:
                if not self.buf:
                    break
                ev.append(("body", bytes(self.buf)))
                self.buf.clear()
                break
            else:
                break
        return ev

    def on_eof(self):
        if self.state == UNTIL:
            self.state = DONE
            return [("done",)]
        if self.state not in (DONE, FAIL):
            self.state = FAIL
            self.error = "connection closed before response completed"
            return [("error", self.error)]
        return []


class SseParser:
    def __init__(self):
        self.buf = bytearray()

    def feed(self, data):
        """returns list of data payload strings (one per SSE event line 'data: ...')"""
        out = []
        self.buf += data
        while True:
            i = self.buf.find(b"\n")
            if i < 0:
                break
            line = bytes(self.buf[:i]).decode("utf-8", "replace")
            del self.buf[: i + 1]
            if line.endswith("\r"):
                line = line[:-1]
            if line.startswith("data:"):
                v = line[5:]
                if v.startswith(" "):
                    v = v[1:]
                out.append(v)
        return out


def chunked(payload, sizes):
    out = b""
    i = 0
    for s in sizes:
        if i >= len(payload):
            break
        part = payload[i : i + s]
        out += f"{len(part):x}\r\n".encode() + part + b"\r\n"
        i += s
    if i < len(payload):
        part = payload[i:]
        out += f"{len(part):x}\r\n".encode() + part + b"\r\n"
    return out + b"0\r\n\r\n"


def drive(raw, split_sizes):
    p = HttpResponseParser(); evs = []
    i = 0
    for s in split_sizes:
        evs += p.feed(raw[i : i + s]); i += s
    evs += p.feed(raw[i:])
    evs += p.on_eof()
    return p, evs


def body_of(evs):
    return b"".join(e[1] for e in evs if e[0] == "body")


ok = True
def check(name, cond):
    global ok
    print(("ok:   " if cond else "FAIL: ") + name)
    ok &= bool(cond)

sse_payload = "".join(
    f"data: {json.dumps({'choices':[{'delta':{'content':w}}]}, ensure_ascii=False)}\n\n" for w in ["Héllo", " wörld", " 😊", "!"]
) + "data: [DONE]\n\n"
sse_payload = sse_payload.encode("utf-8")
head = b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"

random.seed(7)
allgood = True
for trial in range(300):
    raw = head + chunked(sse_payload, [random.randint(1, 40) for _ in range(50)])
    splits = [random.randint(1, 30) for _ in range(random.randint(1, 60))]
    p, evs = drive(raw, splits)
    sp = SseParser(); datas = sp.feed(body_of(evs))
    texts = [json.loads(d)["choices"][0]["delta"]["content"] for d in datas if d != "[DONE]"]
    if not (p.state == DONE and datas[-1] == "[DONE]" and "".join(texts) == "Héllo wörld 😊!" and p.status == 200):
        allgood = False; print("trial failed", trial, p.state, p.error); break
check("300 random chunk/packet splits decode identically (incl. UTF-8 across boundaries)", allgood)

raw = b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"
p, evs = drive(raw, [3, 20, 4])
check("content-length body", p.state == DONE and body_of(evs) == b"hello")

raw = b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 40\r\n\r\n" + b'{"error":{"message":"Loading model"}}'.ljust(40)
p, evs = drive(raw, [10])
check("503 body surfaced", p.status == 503 and b"Loading model" in body_of(evs))

p, evs = drive(b"HTTP/1.1 200 OK\r\n\r\nabc", [5]); check("until-close body ends on EOF", p.state == DONE and body_of(evs) == b"abc")
p, evs = drive(head + b"5\r\nhel", [10]); check("truncated chunked -> error", p.state == FAIL)
p, evs = drive(b"garbage\r\n\r\n", [3]); check("bad status line -> error", p.state == FAIL)
raw = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5;ext=1\r\nhello\r\n0\r\nX-T: y\r\n\r\n"
p, evs = drive(raw, [7, 3]); check("chunk extension + trailer", p.state == DONE and body_of(evs) == b"hello")
sp = SseParser(); d = sp.feed(b"data: a\r\n\r\n: comment\r\ndata:b\n\nevent: x\n"); check("SSE CRLF / no-space / comments", d == ["a", "b"])
print("\nALL PASS" if ok else "\nFAILURES")
raise SystemExit(0 if ok else 1)
