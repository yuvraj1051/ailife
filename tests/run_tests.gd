## Headless unit tests for Milestone 1 (no model, no avatar, no native extension needed).
##
## First time only (creates the class cache + imports assets):
##     godot --headless --path . --import
## Run:
##     godot --headless --path . -s res://tests/run_tests.gd
## Exit code 0 = all passed.
extends SceneTree

var _passed: int = 0
var _failed: int = 0


func _initialize() -> void:
	print("=== AI Companion M1 unit tests ===")
	_test_tag_parser()
	_test_http_parser()
	_test_sse_parser()
	_test_config_store()
	_test_messages_contract()
	_test_budget()
	_test_benchmark_policy()
	_test_arkit_names()
	_test_bone_resolver_names()
	_test_persona_prompt()
	print("")
	print("RESULT: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_passed += 1
		print("  ok    " + name)
	else:
		_failed += 1
		print("  FAIL  " + name + ("  -> " + detail if detail != "" else ""))


# ---------------------------------------------------------------- TagParser --

func _run_tags(chunks: Array) -> Array:
	var p: TagParser = TagParser.new(Messages.VOCAB)
	var events: Array = []
	for c in chunks:
		events.append_array(p.feed(str(c)))
	events.append_array(p.flush())
	var merged: Array = []
	for e in events:
		if e["type"] == "text" and merged.size() > 0 and merged[merged.size() - 1]["type"] == "text":
			merged[merged.size() - 1]["text"] = str(merged[merged.size() - 1]["text"]) + str(e["text"])
		else:
			merged.append(e.duplicate())
	return merged


func _tag(kind: String, name: String, value: float, known: bool = true) -> Dictionary:
	return {"type": "tag", "kind": kind, "name": name, "value": value, "known": known}


func _text(t: String) -> Dictionary:
	return {"type": "text", "text": t}


func _test_tag_parser() -> void:
	print("TagParser")
	_check(_run_tags(["hello world"]) == [_text("hello world")], "plain text")
	_check(_run_tags(["[emo:warm|0.6]Hi"]) == [_tag("emo", "warm", 0.6), _text("Hi")], "simple tag + text")
	_check(_run_tags(["Hey [emo:wa", "rm|0.", "6] you"]) == [_text("Hey "), _tag("emo", "warm", 0.6), _text(" you")], "tag split across chunks")
	var chars: Array = []
	for ch in "A[g:open_palms]B":
		chars.append(ch)
	_check(_run_tags(chars) == [_text("A"), _tag("g", "open_palms", 1.0), _text("B")], "character-by-character stream")
	_check(_run_tags(["see [1] and [note] ok"]) == [_text("see [1] and [note] ok")], "array-like brackets stay text")
	_check(_run_tags(["[foo:bar] x"]) == [_text("[foo:bar] x")], "unknown kind stays text")
	_check(_run_tags(["[emo:joy|7]"]) == [_tag("emo", "joy", 1.0)], "value clamped to 1.0")
	_check(_run_tags(["[nv:chuckle]"]) == [_tag("nv", "chuckle", 1.0)], "missing value defaults to 1.0")
	_check(_run_tags(["[[emo:sad|0.2]"]) == [_text("["), _tag("emo", "sad", 0.2)], "second '[' restarts detection")
	_check(_run_tags(["abc [emo:wa"]) == [_text("abc [emo:wa")], "unterminated tag flushed as text")
	_check(_run_tags(["[hello world] x"]) == [_text("[hello world] x")], "space inside brackets is text")
	_check(_run_tags(["[emo:joy|0.9][g:wave]Hi!"]) == [_tag("emo", "joy", 0.9), _tag("g", "wave", 1.0), _text("Hi!")], "adjacent tags")
	_check(_run_tags(["[EMO:warm]"]) == [_text("[EMO:warm]")], "upper-case is not a tag")
	_check(_run_tags(["[emo:grumpy|0.5]"]) == [_tag("emo", "grumpy", 0.5, false)], "grammar-valid but out-of-vocabulary tag is flagged unknown")
	_check(_run_tags(["[nv:sigh] ok"]) == [_tag("nv", "sigh", 1.0), _text(" ok")], "known non-verbal tag")


# ---------------------------------------------------------- HttpResponseParser --

func _chunked(payload: PackedByteArray, sizes: Array) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	var i: int = 0
	for s in sizes:
		if i >= payload.size():
			break
		var part: PackedByteArray = payload.slice(i, mini(i + int(s), payload.size()))
		out.append_array(("%x\r\n" % part.size()).to_utf8_buffer())
		out.append_array(part)
		out.append_array("\r\n".to_utf8_buffer())
		i += part.size()
	if i < payload.size():
		var rest: PackedByteArray = payload.slice(i)
		out.append_array(("%x\r\n" % rest.size()).to_utf8_buffer())
		out.append_array(rest)
		out.append_array("\r\n".to_utf8_buffer())
	out.append_array("0\r\n\r\n".to_utf8_buffer())
	return out


func _drive(raw: PackedByteArray, splits: Array) -> Dictionary:
	var p: HttpResponseParser = HttpResponseParser.new()
	var events: Array = []
	var i: int = 0
	for s in splits:
		events.append_array(p.feed(raw.slice(i, mini(i + int(s), raw.size()))))
		i += int(s)
		if i >= raw.size():
			break
	if i < raw.size():
		events.append_array(p.feed(raw.slice(i)))
	events.append_array(p.on_eof())
	var body: PackedByteArray = PackedByteArray()
	for e in events:
		if e["t"] == "body":
			body.append_array(e["data"])
	return {"parser": p, "events": events, "body": body}


func _test_http_parser() -> void:
	print("HttpResponseParser")
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	var sse_text: String = ""
	for w in ["H\u00e9llo", " w\u00f6rld", " \U01F60A", "!"]:
		sse_text += "data: " + JSON.stringify({"choices": [{"delta": {"content": w}}]}) + "\n\n"
	sse_text += "data: [DONE]\n\n"
	var payload: PackedByteArray = sse_text.to_utf8_buffer()
	var head: PackedByteArray = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n".to_utf8_buffer()
	var all_good: bool = true
	var fail_detail: String = ""
	for trial in range(200):
		var sizes: Array = []
		for k in range(50):
			sizes.append(rng.randi_range(1, 40))
		var raw: PackedByteArray = head.duplicate()
		raw.append_array(_chunked(payload, sizes))
		var splits: Array = []
		for k in range(rng.randi_range(1, 60)):
			splits.append(rng.randi_range(1, 30))
		var r: Dictionary = _drive(raw, splits)
		var parser: HttpResponseParser = r["parser"]
		var sse: SseParser = SseParser.new()
		var lines: PackedStringArray = sse.feed(r["body"])
		var text: String = ""
		for ln in lines:
			if ln != "[DONE]":
				var j: Variant = JSON.parse_string(ln)
				if j is Dictionary:
					text += str(j["choices"][0]["delta"]["content"])
		if not (parser.is_done() and parser.status == 200 and lines.size() > 0 and lines[lines.size() - 1] == "[DONE]" and text == "H\u00e9llo w\u00f6rld \U01F60A!"):
			all_good = false
			fail_detail = "trial %d state=%d text=%s" % [trial, parser.state, text]
			break
	_check(all_good, "200 random packet/chunk splits decode identically (UTF-8 across boundaries)", fail_detail)

	var r1: Dictionary = _drive("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello".to_utf8_buffer(), [3, 20, 4])
	_check((r1["parser"] as HttpResponseParser).is_done() and (r1["body"] as PackedByteArray).get_string_from_utf8() == "hello", "content-length body")
	var err_body: String = "{\"error\":{\"message\":\"Loading model\"}}"
	var r2: Dictionary = _drive(("HTTP/1.1 503 Service Unavailable\r\nContent-Length: %d\r\n\r\n%s" % [err_body.length(), err_body]).to_utf8_buffer(), [10])
	_check((r2["parser"] as HttpResponseParser).status == 503 and (r2["body"] as PackedByteArray).get_string_from_utf8().contains("Loading model"), "503 body surfaced")
	var r3: Dictionary = _drive("HTTP/1.1 200 OK\r\n\r\nabc".to_utf8_buffer(), [5])
	_check((r3["parser"] as HttpResponseParser).is_done() and (r3["body"] as PackedByteArray).get_string_from_utf8() == "abc", "read-until-close body ends on EOF")
	var r4: Dictionary = _drive((head.get_string_from_utf8() + "5\r\nhel").to_utf8_buffer(), [10])
	_check((r4["parser"] as HttpResponseParser).is_failed(), "truncated chunked response -> failure")
	var r5: Dictionary = _drive("garbage\r\n\r\n".to_utf8_buffer(), [3])
	_check((r5["parser"] as HttpResponseParser).is_failed(), "bad status line -> failure")
	var r6: Dictionary = _drive("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5;ext=1\r\nhello\r\n0\r\nX-T: y\r\n\r\n".to_utf8_buffer(), [7, 3])
	_check((r6["parser"] as HttpResponseParser).is_done() and (r6["body"] as PackedByteArray).get_string_from_utf8() == "hello", "chunk extension + trailer")


func _test_sse_parser() -> void:
	print("SseParser")
	var s: SseParser = SseParser.new()
	var out: PackedStringArray = s.feed("data: a\r\n\r\n: comment\r\ndata:b\n\nevent: x\n".to_utf8_buffer())
	_check(out.size() == 2 and out[0] == "a" and out[1] == "b", "CRLF, no-space and comment lines")
	var s2: SseParser = SseParser.new()
	var bytes: PackedByteArray = "data: caf\u00e9\n".to_utf8_buffer()
	var first: PackedStringArray = s2.feed(bytes.slice(0, 10)) # splits inside the 2-byte character
	var second: PackedStringArray = s2.feed(bytes.slice(10))
	_check(first.size() == 0 and second.size() == 1 and second[0] == "caf\u00e9", "multi-byte UTF-8 split across reads")


# -------------------------------------------------------------- ConfigStore --

func _test_config_store() -> void:
	print("ConfigStore")
	var c: ConfigStore = ConfigStore.new()
	c.data = {"llm": {"ctx": 4096, "threads": 0}, "a": 1}
	c.merge({"llm": {"threads": 6}, "b": 2})
	_check(c.get_value("llm.ctx") == 4096 and c.get_value("llm.threads") == 6 and c.get_value("b") == 2, "deep merge keeps untouched keys")
	_check(c.get_value("llm.missing", "dflt") == "dflt" and c.get_value("x.y.z", 5) == 5, "defaults for missing paths")
	_check(c.set_value("new.nested.key", 3) and c.get_value("new.nested.key") == 3, "set creates intermediate dictionaries")
	_check(not c.set_value("llm.ctx", 4096) and c.set_value("llm.ctx", 2048), "set_value reports change / no change")
	var parsed: Dictionary = ConfigStore.parse_json_dict("{\"k\": [1,2]}")
	_check(parsed.has("k") and ConfigStore.parse_json_dict("not json").is_empty(), "JSON helper")
	var f: FileAccess = FileAccess.open("res://config/defaults.json", FileAccess.READ)
	var defaults: Dictionary = ConfigStore.parse_json_dict(f.get_as_text()) if f != null else {}
	_check(not defaults.is_empty() and defaults.has("llm") and defaults.has("budget") and defaults.has("net"), "res://config/defaults.json parses")
	_check(defaults.get("net", {}).get("allow_loopback_fallback", true) == false, "air-gapped by default (loopback fallback off)")


# ----------------------------------------------------------------- Messages --

func _test_messages_contract() -> void:
	print("Messages (bus contract)")
	_check(Messages.validate("brain.text", {"turn_id": 1, "text": "hi"}) == "", "valid brain.text")
	_check(Messages.validate("brain.text", {"turn_id": 1}) != "", "missing key rejected")
	_check(Messages.validate("brain.text", {"turn_id": "1", "text": "hi"}) != "", "wrong type rejected")
	_check(Messages.validate("brain.text", {"turn_id": 1, "text": "hi", "extra": 1}) != "", "unexpected key rejected")
	_check(Messages.validate("nope.topic", {}) != "", "unknown topic rejected")
	_check(Messages.validate("body.emotion", {"name": "warm", "intensity": 1}) == "", "int accepted for float field")
	_check(Messages.validate("system.config_changed", {"key": "a.b", "value": [1, 2]}) == "", "any-typed optional value")
	_check(Messages.validate("brain.tag", {"turn_id": 1, "kind": "emo", "name": "warm", "value": 0.5, "known": true}) == "", "valid brain.tag")
	var all_have_spec: bool = true
	for topic in Messages.SCHEMA.keys():
		var spec: Dictionary = Messages.SCHEMA[topic]
		if not (spec.has("required") and spec.has("optional")):
			all_have_spec = false
	_check(all_have_spec, "every schema has required + optional")
	_check(Messages.is_known_tag("emo", "warm") and not Messages.is_known_tag("emo", "grumpy") and Messages.is_known_tag("nv", "chuckle"), "vocabulary lookup")
	var topics_ok: bool = true
	for t in [Messages.USER_TEXT, Messages.BRAIN_TOKEN, Messages.BRAIN_TEXT, Messages.BRAIN_TAG, Messages.BRAIN_TURN_DONE, Messages.BODY_EMOTION, Messages.BODY_GESTURE, Messages.BODY_GAZE, Messages.VOICE_NONVERBAL, Messages.VOICE_SPEAK, Messages.SYS_LLM_STATE, Messages.SYS_TELEMETRY, Messages.SYS_CAPABILITY]:
		if not Messages.is_known_topic(t):
			topics_ok = false
	_check(topics_ok, "all topic constants have schemas")


# ------------------------------------------------------------------- Budget --

func _test_budget() -> void:
	print("Budget")
	var limits: Dictionary = {"budget_mb": 4608.0, "headroom_mb": 716.0, "min_fps": 30.0}
	var good: Dictionary = {"peak_total_mb": 4000.0, "min_avail_mb": 900.0, "fps_avg": 45.0, "fps_min": 31.0, "fps_samples": 20}
	_check(bool(Budget.evaluate(good, limits)["all_ok"]), "within budget passes")
	var bad_ram: Dictionary = good.duplicate()
	bad_ram["peak_total_mb"] = 5000.0
	_check(not bool(Budget.evaluate(bad_ram, limits)["ram_budget"]["ok"]), "RAM over budget fails")
	var bad_headroom: Dictionary = good.duplicate()
	bad_headroom["min_avail_mb"] = 300.0
	_check(not bool(Budget.evaluate(bad_headroom, limits)["headroom"]["ok"]), "low free RAM fails headroom")
	var bad_fps: Dictionary = good.duplicate()
	bad_fps["fps_avg"] = 20.0
	_check(not bool(Budget.evaluate(bad_fps, limits)["fps"]["ok"]), "low FPS fails")
	var unknown: Dictionary = {"peak_total_mb": 100.0, "min_avail_mb": Budget.UNKNOWN_SENTINEL, "fps_avg": 0.0, "fps_samples": 0}
	var ev: Dictionary = Budget.evaluate(unknown, limits)
	_check(bool(ev["headroom"]["ok"]) and not bool(ev["headroom"]["known"]) and not bool(ev["fps"]["ok"]), "unknown headroom is not a failure; no FPS samples is")


# --------------------------------------------------------- BenchmarkPolicy --

func _row(id: String, rank: int, tps: float, ttft: float, rss: float, ok: bool = true, backend: String = "cpu") -> Dictionary:
	return {"id": id, "backend": backend, "quality_rank": rank, "ok": ok, "tok_s": tps, "ttft_ms": ttft, "rss_mb": rss}


func _test_benchmark_policy() -> void:
	print("BenchmarkPolicy")
	var cfg: Dictionary = {"target_tok_s": 8.0, "floor_tok_s": 4.0, "max_ttft_ms": 2500.0, "llm_max_mb": 2900.0}
	var d1: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 9.0, 900, 2700), _row("2b", 30, 18.0, 500, 1500)], cfg)
	_check(d1["chosen_id"] == "4b" and d1["tier"] == "target", "best quality that meets target speed wins")
	var d2: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 5.0, 900, 2700), _row("2b", 30, 18.0, 500, 1500)], cfg)
	_check(d2["chosen_id"] == "2b" and d2["tier"] == "target", "slow big model loses to fast smaller one")
	var d3: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 5.0, 900, 2700), _row("2b", 30, 6.0, 500, 1500)], cfg)
	_check(d3["chosen_id"] == "4b" and d3["tier"] == "floor", "nothing hits target: best quality above floor")
	var d4: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 2.0, 900, 2700), _row("2b", 30, 3.0, 500, 1500)], cfg)
	_check(d4["chosen_id"] == "2b" and d4["tier"] == "fallback", "below floor: fastest working model")
	var d5: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 12.0, 900, 3300), _row("2b", 30, 14.0, 500, 1500)], cfg)
	_check(d5["chosen_id"] == "2b", "model exceeding the LLM RAM limit is excluded")
	var d6: Dictionary = BenchmarkPolicy.choose([_row("4b", 40, 12.0, 6000, 2000), _row("2b", 30, 14.0, 500, 1500)], cfg)
	_check(d6["chosen_id"] == "2b", "model with too-slow first token is excluded")
	var d7: Dictionary = BenchmarkPolicy.choose([_row("x", 40, 0.0, 0.0, 0.0, false)], cfg)
	_check(d7["tier"] == "none" and d7["chosen_id"] == "", "nothing working -> none")
	var d8: Dictionary = BenchmarkPolicy.choose([_row("2b", 30, 10.0, 500, 1500, true, "cpu"), _row("2b", 30, 14.0, 500, 1500, true, "vulkan")], cfg)
	_check(d8["chosen_backend"] == "vulkan", "same model: faster backend wins")
	_check(is_equal_approx(BenchmarkPolicy.median([3.0, 1.0, 2.0]), 2.0) and is_equal_approx(BenchmarkPolicy.median([1.0, 2.0, 3.0, 4.0]), 2.5), "median")


# --------------------------------------------------------- avatar utilities --

func _test_arkit_names() -> void:
	print("ArkitNames")
	var uniq: Dictionary = {}
	for n in ArkitNames.ALL:
		uniq[n] = true
	_check(ArkitNames.ALL.size() == 52 and uniq.size() == 52, "exactly 52 unique ARKit names")


func _test_bone_resolver_names() -> void:
	print("BoneResolver")
	_check(BoneResolver.normalize("J_Bip_C_UpperChest") == "jbipcupperchest", "normalize strips punctuation and case")
	_check(BoneResolver.is_finger_bone("LeftIndexProximal") and BoneResolver.is_finger_bone("J_Bip_R_Thumb2") and not BoneResolver.is_finger_bone("LeftHand"), "finger bone detection")
	_check(BoneResolver.is_secondary_bone("J_Sec_Hair1_01") and not BoneResolver.is_secondary_bone("LeftIndexProximal"), "secondary bone detection")
	var sk: Skeleton3D = Skeleton3D.new()
	for n in ["Hips", "Spine", "Chest", "UpperChest", "Neck", "Head", "LeftUpperArm", "RightUpperArm", "LeftHand", "RightHand", "LeftFoot", "RightFoot"]:
		sk.add_bone(n)
	for i in range(1, sk.get_bone_count()):
		sk.set_bone_parent(i, i - 1)
	var m: Dictionary = BoneResolver.resolve(sk)
	_check(int(m["hips"]) == 0 and int(m["head"]) == 5 and int(m["upper_chest"]) == 3 and int(m["left_toes"]) == -1, "resolve() with Godot humanoid names")
	var vrm: Skeleton3D = Skeleton3D.new()
	for n in ["J_Bip_C_Hips", "J_Bip_C_Spine", "J_Bip_C_Chest", "J_Bip_C_Neck", "J_Bip_C_Head"]:
		vrm.add_bone(n)
	var m2: Dictionary = BoneResolver.resolve(vrm)
	_check(int(m2["chest"]) == 2 and int(m2["head"]) == 4, "resolve() with VRM 0.x names")
	var audit: Dictionary = BoneResolver.audit(vrm)
	_check(not bool(audit["skeleton_ok"]) and (audit["missing_required"] as Array).has("left_hand"), "audit reports missing arms/fingers")
	sk.free()
	vrm.free()


func _test_persona_prompt() -> void:
	print("PersonaPrompt")
	var p: String = PersonaPrompt.build("Mira", "Sam")
	_check(p.contains("Mira") and p.contains("Sam") and p.contains("[emo:") and p.contains("warm") and p.contains("chuckle"), "prompt names the companion, user and tag vocabulary")
	_check(not p.contains("%s") and not p.contains("%d"), "no unformatted placeholders left")
