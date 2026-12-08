# Message bus contract (Milestone 1)

Single source of truth: `scripts/core/messages.gd` (constants, vocabulary, schemas, validator).
`Bus.publish(topic, payload)` validates every message; invalid ones are rejected and counted
(`Bus.rejected_count`). Later milestones only **add** topics or **optional** keys.

API
```gdscript
Bus.subscribe("brain.text", callable)      # callable(payload: Dictionary)
Bus.subscribe("*", callable)               # callable(topic: String, payload: Dictionary)
Bus.publish(Messages.BODY_EMOTION, {"name": "warm", "intensity": 0.6})
```

## Topics

| Topic | Required keys | Optional keys | Direction |
|---|---|---|---|
| `user.text` | `text: String` | `source: String` ("typed", "voice", "selftest") | UI/STT → Brain |
| `brain.cancel` | – | – | UI → Brain |
| `brain.turn_started` | `turn_id: int` | `model_id` | Brain → all |
| `brain.token` | `turn_id`, `delta: String` (raw, may contain tags) | – | Brain → debug |
| `brain.text` | `turn_id`, `text` (clean, speakable) | – | Brain → UI, IntentRouter |
| `brain.tag` | `turn_id`, `kind`, `name`, `value: float`, `known: bool` | – | Brain → IntentRouter |
| `brain.turn_done` | `turn_id`, `text`, `ttft_ms`, `tokens`, `tok_s`, `total_ms`, `finish_reason` | `cancelled`, `server_prompt_tok_s`, `server_gen_tok_s` | Brain → all |
| `brain.error` | `turn_id`, `message` | – | Brain → UI |
| `body.emotion` | `name`, `intensity: float` | `turn_id` | IntentRouter → Avatar |
| `body.gesture` | `name` | `turn_id`, `intensity` | IntentRouter → Avatar |
| `body.gaze` | `target` | `turn_id` | IntentRouter → Avatar |
| `voice.nonverbal` | `name` | `turn_id`, `intensity` | IntentRouter → TTS (M2) |
| `voice.speak` | `turn_id`, `text` | – | IntentRouter → TTS (M2) |
| `system.llm_state` | `state` (stopped/starting/ready/error/stopping) | `model_id`, `backend`, `info` | Brain → UI |
| `system.telemetry` | `fps` | `frame_ms`, `ram_total_mb`, `ram_avail_mb`, `app_mb`, `llm_mb`, `total_app_mb`, `budget_mb`, `peak_total_mb` | Governor → UI |
| `system.config_changed` | `key` | `value` (any) | Config → all (hot-swap) |
| `system.capability` | `id`, `state` (unloaded/loading/loaded/failed/denied) | `info` | Governor → UI |

## Inline tags written by the LLM

Grammar: `[kind:name]` or `[kind:name|value]`; `kind ∈ {emo, g, nv, gaze}`; `name = [a-z0-9_]{1,24}`; `value = 0..1` (default 1.0, clamped).

* Tags can arrive split across stream chunks (`[emo:wa` + `rm|0.6]`); the parser buffers up to 40 characters.
* A second `[` restarts detection; whitespace/newline or > 40 characters aborts a candidate → it is emitted as normal text.
* Brackets that are not well-formed tags (`[1]`, `[note]`, `[EMO:warm]`) are normal text.
* Well-formed tags outside the vocabulary are emitted with `known=false`, counted and dropped by the router.

Example stream → events

```
"[emo:amused|0.5][nv:chuckle] Ha, clever. [g:head_tilt] More?"
 → brain.tag emo:amused 0.5     → body.emotion  {amused, 0.5}
 → brain.tag nv:chuckle         → voice.nonverbal {chuckle}
 → brain.text " Ha, clever. "   → voice.speak
 → brain.tag g:head_tilt        → body.gesture {head_tilt}
 → brain.text " More?"          → voice.speak
```

Vocabulary: see `Messages.VOCAB` (emotions, gestures, non-verbals, gaze targets).
