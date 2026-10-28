extends RefCounted

var failures: Array = []


func is_true(cond: bool, msg: String = "expected true") -> void:
	if not cond:
		failures.append(msg)


func eq(actual, expected, msg: String = "") -> void:
	if actual != expected:
		failures.append("%s expected %s, got %s" % [msg, str(expected), str(actual)])


func near(actual: float, expected: float, eps: float = 0.001, msg: String = "") -> void:
	if absf(actual - expected) > eps:
		failures.append("%s expected ~%s, got %s" % [msg, str(expected), str(actual)])
