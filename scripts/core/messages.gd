## The MESSAGE BUS CONTRACT (Milestone 1).
##
## Body, Voice and Brain never call each other directly. They publish and
## subscribe to the topics below on the Bus autoload. Every payload is a
## Dictionary and is validated against SCHEMA. Later milestones only ADD topics
## or optional keys; they never change existing required keys.
##
## Flow:   user.text --> [Brain/LLM] --> brain.token / brain.text / brain.tag
##         brain.tag --(IntentRouter)--> body.* and voice.* intents
class_name Messages
extends RefCounted

# ----- Topics ---------------------------------------------------------------
const USER_TEXT := "user.text"                    # typed (M1) or transcribed (M2) user input
const BRAIN_CANCEL := "brain.cancel"              # request to stop the current generation
const BRAIN_TURN_STARTED := "brain.turn_started"
const BRAIN_TOKEN := "brain.token"                # raw streamed delta (may contain tags)
const BRAIN_TEXT := "brain.text"                  # clean speakable text, tags removed
const BRAIN_TAG := "brain.tag"                    # one parsed inline tag
const BRAIN_TURN_DONE := "brain.turn_done"
const BRAIN_ERROR := "brain.error"

const BODY_EMOTION := "body.emotion"              # {name, intensity}
const BODY_GESTURE := "body.gesture"              # {name}
const BODY_GAZE := "body.gaze"                    # {target}
const VOICE_NONVERBAL := "voice.nonverbal"        # {name}   (consumed by TTS in M2)
const VOICE_SPEAK := "voice.speak"                # {turn_id, text}  (reserved for M2)

const SYS_LLM_STATE := "system.llm_state"
const SYS_TELEMETRY := "system.telemetry"
const SYS_CONFIG_CHANGED := "system.config_changed"
const SYS_CAPABILITY := "system.capability"

# ----- Inline tag vocabulary (what the LLM may write in its stream) -----------
# Grammar:  [kind:name]   or   [kind:name|value]     value = 0..1 (default 1.0)
# Examples: [emo:warm|0.6]  [g:open_palms]  [nv:chuckle]  [gaze:away_up_left]
const VOCAB := {
	"emo": ["neutral", "warm", "joy", "excited", "amused", "curious", "thoughtful",
			"concerned", "sad", "embarrassed", "surprised", "sleepy", "playful", "annoyed"],
	"g": ["nod", "head_tilt", "open_palms", "shrug", "hand_on_heart", "cover_mouth",
			"cross_arms", "wave", "point", "lean_in", "eye_roll", "smirk"],
	"nv": ["chuckle", "laugh", "sigh", "gasp", "hmm", "uhhuh", "breath"],
	"gaze": ["user", "away_up_left", "away_up_right", "away_down", "room"],
}

# ----- Payload schemas: topic -> {required: {key: type}, optional: {key: type}} --
# Types use Godot's TYPE_* constants. TYPE_FLOAT also accepts ints.
const SCHEMA := {
	"user.text": {"required": {"text": TYPE_STRING}, "optional": {"source": TYPE_STRING}},
	"brain.cancel": {"required": {}, "optional": {}},
	"brain.turn_started": {"required": {"turn_id": TYPE_INT}, "optional": {"model_id": TYPE_STRING}},
	"brain.token": {"required": {"turn_id": TYPE_INT, "delta": TYPE_STRING}, "optional": {}},
	"brain.text": {"required": {"turn_id": TYPE_INT, "text": TYPE_STRING}, "optional": {}},
	"brain.tag": {
		"required": {"turn_id": TYPE_INT, "kind": TYPE_STRING, "name": TYPE_STRING, "value": TYPE_FLOAT, "known": TYPE_BOOL},
		"optional": {},
	},
	"brain.turn_done": {
		"required": {"turn_id": TYPE_INT, "text": TYPE_STRING, "ttft_ms": TYPE_FLOAT, "tokens": TYPE_INT,
				"tok_s": TYPE_FLOAT, "total_ms": TYPE_FLOAT, "finish_reason": TYPE_STRING},
		"optional": {"cancelled": TYPE_BOOL, "server_prompt_tok_s": TYPE_FLOAT, "server_gen_tok_s": TYPE_FLOAT},
	},
	"brain.error": {"required": {"turn_id": TYPE_INT, "message": TYPE_STRING}, "optional": {}},
	"body.emotion": {"required": {"name": TYPE_STRING, "intensity": TYPE_FLOAT}, "optional": {"turn_id": TYPE_INT}},
	"body.gesture": {"required": {"name": TYPE_STRING}, "optional": {"turn_id": TYPE_INT, "intensity": TYPE_FLOAT}},
	"body.gaze": {"required": {"target": TYPE_STRING}, "optional": {"turn_id": TYPE_INT}},
	"voice.nonverbal": {"required": {"name": TYPE_STRING}, "optional": {"turn_id": TYPE_INT, "intensity": TYPE_FLOAT}},
	"voice.speak": {"required": {"turn_id": TYPE_INT, "text": TYPE_STRING}, "optional": {}},
	"system.llm_state": {
		"required": {"state": TYPE_STRING},
		"optional": {"model_id": TYPE_STRING, "backend": TYPE_STRING, "info": TYPE_STRING},
	},
	"system.telemetry": {
		"required": {"fps": TYPE_FLOAT},
		"optional": {"frame_ms": TYPE_FLOAT, "ram_total_mb": TYPE_FLOAT, "ram_avail_mb": TYPE_FLOAT,
				"app_mb": TYPE_FLOAT, "llm_mb": TYPE_FLOAT, "total_app_mb": TYPE_FLOAT,
				"budget_mb": TYPE_FLOAT, "peak_total_mb": TYPE_FLOAT},
	},
	"system.config_changed": {"required": {"key": TYPE_STRING}, "optional": {"value": TYPE_NIL}},
	"system.capability": {"required": {"id": TYPE_STRING, "state": TYPE_STRING}, "optional": {"info": TYPE_STRING}},
}


static func is_known_topic(topic: String) -> bool:
	return SCHEMA.has(topic)


static func is_known_tag(kind: String, tag_name: String) -> bool:
	if not VOCAB.has(kind):
		return false
	return (VOCAB[kind] as Array).has(tag_name)


## Returns "" if the payload is valid for the topic, otherwise a human-readable error.
static func validate(topic: String, payload: Dictionary) -> String:
	if not SCHEMA.has(topic):
		return "unknown topic '%s'" % topic
	var spec: Dictionary = SCHEMA[topic]
	var required: Dictionary = spec["required"]
	var optional: Dictionary = spec["optional"]
	for key in required.keys():
		if not payload.has(key):
			return "topic '%s': missing required key '%s'" % [topic, key]
		if not _type_ok(payload[key], required[key]):
			return "topic '%s': key '%s' has wrong type (%s)" % [topic, key, type_string(typeof(payload[key]))]
	for key in payload.keys():
		if required.has(key):
			continue
		if not optional.has(key):
			return "topic '%s': unexpected key '%s'" % [topic, key]
		if not _type_ok(payload[key], optional[key]):
			return "topic '%s': key '%s' has wrong type (%s)" % [topic, key, type_string(typeof(payload[key]))]
	return ""


static func _type_ok(value: Variant, expected: int) -> bool:
	var t: int = typeof(value)
	if expected == TYPE_NIL:
		return true # "any"
	if expected == TYPE_FLOAT:
		return t == TYPE_FLOAT or t == TYPE_INT
	return t == expected
