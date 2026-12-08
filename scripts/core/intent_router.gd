## IntentRouter: translates the Brain's low-level output into intents for the
## other modules, so Body and Voice never parse LLM text themselves.
##   brain.tag  emo:*   -> body.emotion    {name, intensity}
##   brain.tag  g:*     -> body.gesture    {name}
##   brain.tag  gaze:*  -> body.gaze       {target}
##   brain.tag  nv:*    -> voice.nonverbal {name}
##   brain.text         -> voice.speak     {text}      (consumed by TTS in Milestone 2)
## Tags outside the vocabulary (known == false) are counted and dropped.
class_name IntentRouter
extends Node

var dropped_unknown: int = 0
var routed: int = 0


func _ready() -> void:
	Bus.subscribe(Messages.BRAIN_TAG, _on_tag)
	Bus.subscribe(Messages.BRAIN_TEXT, _on_text)


func _exit_tree() -> void:
	Bus.unsubscribe(Messages.BRAIN_TAG, _on_tag)
	Bus.unsubscribe(Messages.BRAIN_TEXT, _on_text)


func _on_text(p: Dictionary) -> void:
	Bus.publish(Messages.VOICE_SPEAK, {"turn_id": p["turn_id"], "text": p["text"]})


func _on_tag(p: Dictionary) -> void:
	if not bool(p["known"]):
		dropped_unknown += 1
		AppLog.warn("IntentRouter", "dropped unknown tag [%s:%s]" % [p["kind"], p["name"]])
		return
	routed += 1
	match str(p["kind"]):
		"emo":
			Bus.publish(Messages.BODY_EMOTION, {"name": p["name"], "intensity": p["value"], "turn_id": p["turn_id"]})
		"g":
			Bus.publish(Messages.BODY_GESTURE, {"name": p["name"], "intensity": p["value"], "turn_id": p["turn_id"]})
		"gaze":
			Bus.publish(Messages.BODY_GAZE, {"target": p["name"], "turn_id": p["turn_id"]})
		"nv":
			Bus.publish(Messages.VOICE_NONVERBAL, {"name": p["name"], "intensity": p["value"], "turn_id": p["turn_id"]})
