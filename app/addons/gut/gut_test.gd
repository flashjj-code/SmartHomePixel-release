extends RefCounted
class_name GutTest

var _failures: Array[String] = []

func assert_true(value: bool, message: String = "") -> void:
	if not value:
		_failures.append(message if not message.is_empty() else "expected true")

func assert_false(value: bool, message: String = "") -> void:
	if value:
		_failures.append(message if not message.is_empty() else "expected false")

func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if actual != expected:
		_failures.append(message if not message.is_empty() else "expected %s, got %s" % [expected, actual])

func failures() -> Array[String]:
	return _failures

func failure_messages() -> String:
	return "; ".join(_failures)
