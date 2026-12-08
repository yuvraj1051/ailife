"""Prototype of the streaming inline-tag parser (mirrors scripts/core/tag_parser.gd).

Grammar: [kind:name] or [kind:name|value]
  kind  in KINDS, name = [a-z0-9_]{1,24}, value = unsigned decimal (clamped 0..1)
Anything that starts with '[' but is not a well-formed tag is emitted as plain text.
Tags may be split across stream chunks.
"""
import re

KINDS = {"emo", "g", "nv", "gaze"}
MAX_TAG_LEN = 40
TAG_RE = re.compile(r"^\[([a-z]{1,8}):([a-z0-9_]{1,24})(?:\|([0-9]*\.?[0-9]+))?\]$")


class TagParser:
    def __init__(self):
        self.buf = ""      # pending text starting with '['
        self.events = []

    def _text(self, s, out):
        if s:
            if out and out[-1]["type"] == "text":
                out[-1]["text"] += s
            else:
                out.append({"type": "text", "text": s})

    def _resolve(self, candidate, out):
        m = TAG_RE.match(candidate)
        if m and m.group(1) in KINDS:
            v = 1.0
            if m.group(3) is not None:
                v = min(1.0, max(0.0, float(m.group(3))))
            out.append({"type": "tag", "kind": m.group(1), "name": m.group(2), "value": v})
            return True
        return False

    def feed(self, chunk):
        out = []
        for ch in chunk:
            if self.buf:
                self.buf += ch
                if ch == "]":
                    if not self._resolve(self.buf, out):
                        self._text(self.buf, out)
                    self.buf = ""
                elif ch == "[":
                    # restart: everything before this '[' is plain text
                    self._text(self.buf[:-1], out)
                    self.buf = "["
                elif len(self.buf) > MAX_TAG_LEN or ch in "\n\r \t":
                    self._text(self.buf, out)
                    self.buf = ""
            elif ch == "[":
                self.buf = "["
            else:
                self._text(ch, out)
        return out

    def flush(self):
        out = []
        if self.buf:
            self._text(self.buf, out)
            self.buf = ""
        return out


def run(chunks):
    p = TagParser()
    evs = []
    for c in chunks:
        evs += p.feed(c)
    evs += p.flush()
    merged = []
    for e in evs:
        if e["type"] == "text" and merged and merged[-1]["type"] == "text":
            merged[-1]["text"] += e["text"]
        else:
            merged.append(e)
    return merged


def check(name, got, want):
    ok = got == want
    print(("ok:   " if ok else "FAIL: ") + name)
    if not ok:
        print("   got ", got)
        print("   want", want)
    return ok


ok = True
ok &= check("plain", run(["hello world"]), [{"type": "text", "text": "hello world"}])
ok &= check("simple tag", run(["[emo:warm|0.6]Hi"]),
            [{"type": "tag", "kind": "emo", "name": "warm", "value": 0.6}, {"type": "text", "text": "Hi"}])
ok &= check("split across chunks", run(["Hey [emo:wa", "rm|0.", "6] you"]),
            [{"type": "text", "text": "Hey "}, {"type": "tag", "kind": "emo", "name": "warm", "value": 0.6},
             {"type": "text", "text": " you"}])
ok &= check("char by char", run(list("A[g:open_palms]B")),
            [{"type": "text", "text": "A"}, {"type": "tag", "kind": "g", "name": "open_palms", "value": 1.0},
             {"type": "text", "text": "B"}])
ok &= check("array-like text kept", run(["see [1] and [note] ok"]),
            [{"type": "text", "text": "see [1] and [note] ok"}])
ok &= check("unknown kind kept as text", run(["[foo:bar] x"]), [{"type": "text", "text": "[foo:bar] x"}])
ok &= check("value clamp", run(["[emo:joy|7]"]), [{"type": "tag", "kind": "emo", "name": "joy", "value": 1.0}])
ok &= check("no value defaults 1.0", run(["[nv:chuckle]"]), [{"type": "tag", "kind": "nv", "name": "chuckle", "value": 1.0}])
ok &= check("restart on second [", run(["[[emo:sad|0.2]"]),
            [{"type": "text", "text": "["}, {"type": "tag", "kind": "emo", "name": "sad", "value": 0.2}])
ok &= check("unterminated flushed", run(["abc [emo:wa"]), [{"type": "text", "text": "abc [emo:wa"}])
ok &= check("space inside breaks", run(["[hello world] x"]), [{"type": "text", "text": "[hello world] x"}])
ok &= check("two tags adjacent", run(["[emo:joy|0.9][g:wave]Hi!"]),
            [{"type": "tag", "kind": "emo", "name": "joy", "value": 0.9}, {"type": "tag", "kind": "g", "name": "wave", "value": 1.0},
             {"type": "text", "text": "Hi!"}])
ok &= check("too long bracket is text", run(["[" + "a" * 60 + "]"]), [{"type": "text", "text": "[" + "a" * 60 + "]"}])
ok &= check("uppercase not a tag", run(["[EMO:warm]"]), [{"type": "text", "text": "[EMO:warm]"}])
print("\nALL PASS" if ok else "\nFAILURES")
raise SystemExit(0 if ok else 1)
