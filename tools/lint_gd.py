#!/usr/bin/env python3
"""Lightweight static checks for the project's GDScript (no Godot needed).

It is NOT a replacement for the Godot parser, but it catches the typical slips:
  * space indentation / mixed indentation
  * unbalanced (), [], {} and unterminated strings
  * block headers missing the trailing ':'
  * `:=` type inference from Variant-returning expressions (a parse error in Godot 4)
  * references like `SomeClass.member` / `Autoload.member` that do not exist in the
    project's own scripts
Usage:  python3 tools/lint_gd.py            (exit code 1 if problems were found)
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
problems = []


def report(path, line_no, msg):
    problems.append("%s:%d: %s" % (os.path.relpath(path, ROOT), line_no, msg))


def gd_files():
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in (".godot", "godot-cpp", "build", "addons", "tools_cache")]
        for f in files:
            if f.endswith(".gd"):
                yield os.path.join(base, f)


def strip_strings_and_comments(line, state):
    """Removes string contents and comments. state['triple'] tracks multi-line strings."""
    out = []
    i = 0
    n = len(line)
    while i < n:
        if state["triple"]:
            j = line.find('"""', i)
            if j < 0:
                return "".join(out), True
            state["triple"] = False
            i = j + 3
            continue
        c = line[i]
        if c == "#":
            break
        if line.startswith('"""', i):
            state["triple"] = True
            i += 3
            continue
        if c in "\"'":
            q = c
            i += 1
            while i < n and line[i] != q:
                if line[i] == "\\":
                    i += 1
                i += 1
            if i >= n:
                return "".join(out), "unterminated"
            i += 1
            out.append('""')
            continue
        out.append(c)
        i += 1
    return "".join(out), False


# ---- collect declarations of the project's own scripts -------------------------
decls = {}      # class/autoload name -> set of member names
autoloads = {}
proj = open(os.path.join(ROOT, "project.godot"), encoding="utf-8").read()
for m in re.finditer(r'^(\w+)="\*res://(.+?)"$', proj, re.M):
    autoloads[m.group(1)] = os.path.join(ROOT, m.group(2))

file_members = {}
class_files = {}
for path in gd_files():
    src = open(path, encoding="utf-8").read()
    members = set(["new", "free", "queue_free", "get_class", "connect", "emit", "name", "set", "get", "call", "duplicate"])
    for m in re.finditer(r"^\s*(?:static\s+)?func\s+(\w+)", src, re.M):
        members.add(m.group(1))
    for m in re.finditer(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*var\s+(\w+)", src, re.M):
        members.add(m.group(1))
    for m in re.finditer(r"^\s*const\s+(\w+)", src, re.M):
        members.add(m.group(1))
    for m in re.finditer(r"^\s*signal\s+(\w+)", src, re.M):
        members.add(m.group(1))
    for m in re.finditer(r"^\s*enum\s+(\w+)\s*\{([^}]*)\}", src, re.M):
        members.add(m.group(1))
        for v in re.findall(r"(\w+)", m.group(2)):
            members.add(v)
    file_members[path] = members
    cm = re.search(r"^class_name\s+(\w+)", src, re.M)
    if cm:
        class_files[cm.group(1)] = path

# inherited members for classes that extend our own classes
for path in list(file_members):
    src = open(path, encoding="utf-8").read()
    em = re.search(r"^extends\s+(\w+)", src, re.M)
    seen = 0
    while em and em.group(1) in class_files and seen < 5:
        parent = class_files[em.group(1)]
        file_members[path] |= file_members[parent]
        src = open(parent, encoding="utf-8").read()
        em = re.search(r"^extends\s+(\w+)", src, re.M)
        seen += 1

BLOCK_RE = re.compile(r"^(if|elif|else|for|while|match|func|static func|class)\b")
VARIANT_INFER_RE = re.compile(r":=\s*.*(\.get\(|get_value\(|\[\s*\"|\[\s*\w+\s*\]|\.pop_front\(|\.pop_back\(|JSON\.parse_string|load\(|ClassDB\.instantiate)")

for path in gd_files():
    state = {"triple": False}
    depth = {"(": 0, "[": 0, "{": 0}
    lines = open(path, encoding="utf-8").read().split("\n")
    open_line = {}
    for no, raw in enumerate(lines, 1):
        stripped, flag = strip_strings_and_comments(raw, state)
        if flag == "unterminated":
            report(path, no, "unterminated string")
            continue
        if state["triple"] and flag is True:
            continue
        if raw.strip() == "":
            continue
        indent = raw[: len(raw) - len(raw.lstrip())]
        if depth["("] == 0 and depth["["] == 0 and depth["{"] == 0:
            if " " in indent:
                report(path, no, "space indentation (use tabs)")
        body = stripped.strip()
        # balance
        for ch in stripped:
            if ch in "([{":
                depth[ch] += 1
            elif ch in ")]}":
                key = {")": "(", "]": "[", "}": "{"}[ch]
                depth[key] -= 1
                if depth[key] < 0:
                    report(path, no, "unmatched '%s'" % ch)
                    depth[key] = 0
        # block header colon
        if body and BLOCK_RE.match(body) and depth["("] == 0 and depth["["] == 0 and depth["{"] == 0:
            if not (body.endswith(":") or ":" in body):
                report(path, no, "block header without ':'")
        # := with Variant-looking RHS
        rhs = body.split(":=", 1)[1].strip() if ":=" in body else ""
        if body.startswith("var ") and ":=" in body and not rhs.startswith(("[", "{", '"')) and VARIANT_INFER_RE.search(body):
            report(path, no, "':=' with a Variant-returning expression may not compile; give the variable an explicit type")
        # references to project classes / autoloads
        for m in re.finditer(r"\b([A-Z]\w+)\.(\w+)", body):
            cls, member = m.group(1), m.group(2)
            target = None
            if cls in class_files:
                target = class_files[cls]
            elif cls in autoloads:
                target = autoloads[cls]
            if target and member not in file_members.get(target, set()):
                report(path, no, "'%s.%s' is not declared in %s" % (cls, member, os.path.relpath(target, ROOT)))
    if sum(depth.values()) != 0:
        report(path, len(lines), "unbalanced brackets at end of file %s" % depth)

if problems:
    print("\n".join(problems))
    print("\n%d problem(s)" % len(problems))
    sys.exit(1)
print("lint_gd: no problems found in %d files" % sum(1 for _ in gd_files()))
