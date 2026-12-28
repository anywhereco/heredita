class_name Task
extends RefCounted

var function: Callable
## In microseconds.
var delay: int
## In microseconds.
var timestamp_of_next_call: int


func _init(fn: Callable, _delay: float, call_immediately: bool = false) -> void:
	function = fn
	delay = maxi(1, int(_delay * 1_000_000))
	timestamp_of_next_call = Time.get_ticks_usec() + (0 if call_immediately else delay)


func poll() -> void:
	var now := Time.get_ticks_usec()
	if now > timestamp_of_next_call:
		timestamp_of_next_call = now + delay
		function.call()


func should_call() -> bool:
	return Time.get_ticks_usec() > timestamp_of_next_call
