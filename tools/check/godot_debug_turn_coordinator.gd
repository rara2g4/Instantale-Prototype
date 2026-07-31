extends SceneTree


const TurnCoordinatorScript = preload("res://scripts/application/TurnCoordinator.gd")

var findings: Array[String] = []


class MockBackend:
	extends RefCounted
	var timeout: float = 0.0
	var begin_count: int = 0
	var cancel_count: int = 0

	func begin_turn_request() -> void:
		begin_count += 1

	func cancel_current_request() -> void:
		cancel_count += 1

	func set_timeout(value: float) -> void:
		timeout = value


class MockSession:
	extends RefCounted
	var sequence: int = 0

	func begin_request() -> String:
		sequence += 1
		return "request-%s" % sequence


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var backend := MockBackend.new()
	var coordinator = TurnCoordinatorScript.new(backend)
	var session := MockSession.new()

	var request_id: String = coordinator.begin_turn(session, "鐘について聞く", "talk")
	expect_equal(request_id, "request-1", "request id")
	expect_true(coordinator.is_active(request_id), "開始したリクエストがactiveではありません。")
	expect_equal(backend.begin_count, 1, "backend begin count")
	expect_equal(backend.timeout, 45.0, "decision timeout")

	coordinator.set_decision({"decision_type": "talk"})
	coordinator.set_turn_applied(true)
	coordinator.begin_presentation()
	expect_equal(backend.timeout, 20.0, "presentation timeout")

	var cancelled: Dictionary = coordinator.cancel_current_turn()
	expect_true(bool(cancelled.get("cancelled", false)), "進行中ターンを中止できません。")
	expect_equal(str(cancelled.get("phase", "")), "presentation", "cancelled phase")
	expect_true(bool(cancelled.get("turn_applied", false)), "正式反映済み状態が中止結果へ残りません。")
	expect_equal(backend.cancel_count, 1, "backend cancel count")
	expect_true(not coordinator.is_active(request_id), "中止後もリクエストがactiveです。")

	coordinator.clear_pending()
	expect_equal(coordinator.pending_player_input, "", "cleared player input")
	expect_true(coordinator.pending_decision.is_empty(), "中止後の判断候補が残っています。")
	finish()


func expect_true(value: bool, message: String) -> void:
	if not value:
		findings.append(message)


func expect_equal(actual: Variant, expected: Variant, label: String) -> void:
	if actual != expected:
		findings.append("%s: expected=%s actual=%s" % [label, expected, actual])


func finish() -> void:
	if findings.is_empty():
		print("TURN_COORDINATOR_PASS")
		quit(0)
		return
	for finding in findings:
		push_error(finding)
	print("TURN_COORDINATOR_FAIL count=%s" % findings.size())
	quit(1)
