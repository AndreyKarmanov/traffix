extends SceneTree
## Run: godot --headless --script res://tests/run_tests.gd
## Test files are tests/test_*.gd; each has methods named test_*.

const Assert = preload("res://tests/assert.gd")


func _init() -> void:
	var failed := 0
	var total := 0
	var dir := DirAccess.open("res://tests")
	var files: Array = []
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			files.append(f)
	files.sort()
	for f in files:
		var script = load("res://tests/" + f)
		if script == null:
			failed += 1
			total += 1
			print("FAIL ", f, " failed to load")
			continue
		var methods: Array = []
		for m in script.get_script_method_list():
			if m.name.begins_with("test_"):
				methods.append(m.name)
		methods.sort()
		for m in methods:
			var inst = script.new()
			inst.a = Assert.new()
			total += 1
			inst.call(m)
			if inst.a.failures.is_empty():
				print("PASS ", f, " ", m)
			else:
				failed += 1
				print("FAIL ", f, " ", m)
				for msg in inst.a.failures:
					print("     ", msg)
	print("%d/%d passed" % [total - failed, total])
	quit(1 if failed > 0 else 0)
