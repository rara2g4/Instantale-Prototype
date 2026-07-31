extends SceneTree


# ==========================================================
# AI問い合わせ中止の回帰テスト
# 通信完了シグナルが返らない状況でも、UIとターンが復旧することを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
var findings: Array[String] = []
var cancel_completion_count: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = await spawn_scene()
	test_opening_explains_dangerous_retreat(scene)
	test_cancel_during_decision_restores_input(scene)
	test_cancel_during_presentation_keeps_state_without_fallback(scene)
	await destroy_scene(scene)

	if findings.is_empty():
		print("REQUEST_CANCEL_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("REQUEST_CANCEL_FAIL: %s" % finding)
	quit(1)


# ----------------------------------------------------------
# 安全な帰路がないことと、危険な撤退が可能なことを同時に提示します。
# ----------------------------------------------------------
func test_opening_explains_dangerous_retreat(scene) -> void:
	var prologue := str((scene.scenario_data.get("scenario", {}) as Dictionary).get("prologue", ""))
	if not prologue.contains("村を去る選択まで奪われたわけではない"):
		findings.append("オープニングから危険な撤退が可能だと読み取れません。")
	var memory_joined := "\n".join(scene.session.memory_log)
	if not memory_joined.contains("撤退の選択は残されている"):
		findings.append("初期記憶に撤退可能性が保存されていません。")


# ----------------------------------------------------------
# 進行判断の通信中止では、正式状態を変えず入力文を復元します。
# ----------------------------------------------------------
func test_cancel_during_decision_restores_input(scene) -> void:
	cancel_completion_count = 0
	var completion_callable := Callable(self, "_on_cancel_completion_emitted")
	if not scene.backend.http_request.request_completed.is_connected(completion_callable):
		scene.backend.http_request.request_completed.connect(completion_callable)
	scene.set_action_mode("talk")
	scene.turn_coordinator.request_is_running = true
	scene.turn_coordinator.active_request_id = "req_cancel_decision"
	scene.turn_coordinator.active_request_phase = "decision"
	scene.turn_coordinator.pending_player_input = "鐘についてもう少し考える"
	scene.turn_coordinator.pending_action_mode = "talk"
	scene.turn_coordinator.pending_decision = {}
	scene.turn_coordinator.pending_turn_applied = false
	# 実通信の代わりに「通信待機中」の状態を作り、
	# 中止時に待機解除シグナルまで発火するか確認します。
	scene.backend.request_in_flight = true
	scene.input_line.text = ""
	scene.send_input_enabled(false)

	scene._on_cancel_pressed()

	if scene.turn_coordinator.request_is_running or not scene.turn_coordinator.active_request_id.is_empty():
		findings.append("進行判断を中止しても通信中状態が解除されません。")
	if not scene.input_line.editable or scene.send_button.disabled:
		findings.append("進行判断を中止しても入力操作が復旧しません。")
	if scene.input_line.text != "鐘についてもう少し考える":
		findings.append("進行判断を中止した入力文が復元されません。")
	if not scene.status_label.text.contains("入力内容は保持"):
		findings.append("進行判断中止後の状態がプレイヤーへ説明されません。")
	if scene.backend.request_in_flight:
		findings.append("進行判断を中止しても通信待機状態が残っています。")
	if cancel_completion_count != 1:
		findings.append("進行判断の中止時に通信待機を解除する完了通知が発火しません。")
	if scene.backend.http_request.request_completed.is_connected(completion_callable):
		scene.backend.http_request.request_completed.disconnect(completion_callable)


# ----------------------------------------------------------
# 演出生成中は正式効果が適用済みなので、物語本文を追加せずターンを完了します。
# ----------------------------------------------------------
func test_cancel_during_presentation_keeps_state_without_fallback(scene) -> void:
	var start_turn: int = scene.session.turn_count
	var start_log_size: int = scene.session.transcript.size()
	scene.retry_button.visible = false
	scene.turn_coordinator.request_is_running = true
	scene.turn_coordinator.active_request_id = "req_cancel_presentation"
	scene.turn_coordinator.active_request_phase = "presentation"
	scene.turn_coordinator.pending_player_input = "こんにちは"
	scene.turn_coordinator.pending_action_mode = "talk"
	scene.turn_coordinator.pending_decision = {
		"decision_type": "talk",
		"intent_id": "ask_about_haru_letter",
		"outcome": "success",
		"target": {"kind": "character", "id": "mina", "label": "ミナ"},
		"effect_ids": ["intent:ask_about_haru_letter"],
		"ending_candidate_id": "",
		"evidence": [],
		"reason": "回帰テスト",
		"needs_clarification": false
	}
	scene.turn_coordinator.pending_turn_applied = true
	scene.session.last_director_payload = {
		"_request_id": "req_cancel_presentation",
		"turn_decision": scene.turn_coordinator.pending_decision.duplicate(true)
	}
	scene.send_input_enabled(false)

	scene._on_cancel_pressed()

	if scene.session.turn_count != start_turn + 1:
		findings.append("演出生成中止後に採用済みターンが完了していません。")
	if scene.session.transcript.size() != start_log_size:
		findings.append("演出生成中止後に、AIが生成していない物語本文が追加されています。")
	if not scene.input_line.editable or scene.send_button.disabled:
		findings.append("演出生成を中止しても入力操作が復旧しません。")
	if not scene.status_label.text.contains("演出生成を中止") \
		or not scene.status_label.text.contains("進行状態は確定済み"):
		findings.append("演出生成中止後の完了状態が表示されません。")
	if scene.session.turn_events.is_empty() or str((scene.session.turn_events[-1] as Dictionary).get("status", "")) != "accepted":
		findings.append("演出生成中止後の採用ターンが監査履歴へ保存されません。")


func _on_cancel_completion_emitted(
	_result: int,
	_response_code: int,
	_headers: PackedStringArray,
	_body: PackedByteArray
) -> void:
	cancel_completion_count += 1


func spawn_scene():
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func destroy_scene(scene: Node) -> void:
	if scene != null:
		scene.queue_free()
		await process_frame
