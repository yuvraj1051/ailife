## Bus autoload: the message bus every module talks through.
## - subscribe(topic, callable)   callable receives (payload: Dictionary)
## - subscribe("*", callable)     callable receives (topic: String, payload: Dictionary)
## - publish(topic, payload)      validated against Messages.SCHEMA; invalid messages
##                                are rejected (strict mode) and logged.
extends Node

signal message_published(topic: String, payload: Dictionary)

const LOG_MAX := 400

var strict: bool = true
var history: Array = []    # newest last: {"t": msec, "topic": String, "payload": Dictionary}
var rejected_count: int = 0

var _subs: Dictionary = {}  # topic -> Array[Callable]


func subscribe(topic: String, callback: Callable) -> void:
	if not _subs.has(topic):
		_subs[topic] = []
	var list: Array = _subs[topic]
	if not list.has(callback):
		list.append(callback)


func unsubscribe(topic: String, callback: Callable) -> void:
	if _subs.has(topic):
		(_subs[topic] as Array).erase(callback)


## Returns true if the message was accepted and delivered.
func publish(topic: String, payload: Dictionary = {}) -> bool:
	var err: String = Messages.validate(topic, payload)
	if err != "":
		rejected_count += 1
		push_warning("[Bus] rejected message: " + err)
		if strict:
			return false
	history.append({"t": Time.get_ticks_msec(), "topic": topic, "payload": payload})
	if history.size() > LOG_MAX:
		history.pop_front()
	message_published.emit(topic, payload)
	_deliver(topic, payload)
	return true


func _deliver(topic: String, payload: Dictionary) -> void:
	if _subs.has(topic):
		for cb in (_subs[topic] as Array).duplicate():
			var c: Callable = cb
			if c.is_valid():
				c.call(payload)
			else:
				(_subs[topic] as Array).erase(cb)
	if _subs.has("*"):
		for cb2 in (_subs["*"] as Array).duplicate():
			var c2: Callable = cb2
			if c2.is_valid():
				c2.call(topic, payload)
			else:
				(_subs["*"] as Array).erase(cb2)
