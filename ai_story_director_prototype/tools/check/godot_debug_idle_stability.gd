extends SceneTree


# ==========================================================
# 長文デバッグ表示の安定性確認スクリプト
# `直近の AI JSON` に長い文字列が入っても、
# スクリプト側が安定して処理できるかを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const ITERATIONS := 240


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	for index in range(ITERATIONS):
		scene.session.last_director_payload = build_large_payload(index)
		scene.refresh_debug_label()
		if index % 40 == 0:
			print("IDLE_STABILITY_NOTE: iteration=%s visible_chars=%s" % [
				index,
				scene.debug_label.text.length()
			])
		await process_frame
		if scene.debug_label.text.length() > 7500:
			push_error("IDLE_STABILITY_FAIL: debug preview exceeded display limit")
			quit(1)
			return

	# 相談100ターン相当の応答適用を行い、重いUI更新経路と状態不変性も確認します。
	var initial_flags: Dictionary = scene.session.flags.duplicate(true)
	var initial_inventory: Array = scene.session.inventory.duplicate(true)
	var initial_location_id: String = scene.session.current_location_id
	for index in range(100):
		var accepted: bool = scene.handle_director_payload(build_consult_payload(index), "現在の状況を整理して", "consult")
		if not accepted:
			push_error("IDLE_STABILITY_FAIL: consult payload was rejected at iteration %s" % index)
			quit(1)
			return
		if index % 20 == 0:
			await process_frame
	if scene.session.flags != initial_flags or scene.session.inventory != initial_inventory or scene.session.current_location_id != initial_location_id:
		push_error("IDLE_STABILITY_FAIL: read-only consult changed formal state")
		quit(1)
		return
	if scene.session.ending_reached:
		push_error("IDLE_STABILITY_FAIL: consult finalized an ending")
		quit(1)
		return

	print("IDLE_STABILITY_PASS")
	quit(0)


func build_large_payload(index: int) -> Dictionary:
	var repeated_text := "長文テスト " + ("0123456789abcdef".repeat(500))
	return {
		"assistant_reply": {
			"speaker": "tester",
			"text": repeated_text
		},
		"narration": repeated_text,
		"state_updates": {
			"summary": "iteration=%s" % index,
			"memory_log_add": [repeated_text]
		},
		"action_interpretation": {
			"intent_id": "none",
			"confidence": 1.0,
			"reason": repeated_text
		},
		"ending_judgment": {
			"candidate_id": "",
			"confidence": 0.0,
			"reason": repeated_text,
			"epilogue": repeated_text
		},
		"_raw_text": repeated_text
	}


func build_consult_payload(index: int) -> Dictionary:
	# ----------------------------------------------------------
	# AIが相談回答へ誤って更新案を混ぜるケースです。
	# 検証層が本文だけを採用し、その他を破棄することを確認します。
	# ----------------------------------------------------------

	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "fake-speaker", "text": "相談回答 %s" % index},
		"narration": "",
		"state_updates": {
			"summary": "相談",
			"flags": [{"id": "bell_incident_known", "value": true, "reason": "相談に混入"}],
			"inventory_add": [],
			"inventory_remove": [],
			"memory_log_add": [],
			"selected_character_id": "toma",
			"requested_location_id": "forest_entrance",
			"location_updates": []
		},
		"action_interpretation": {"intent_id": "leave_village_without_solving", "confidence": 1.0, "reason": "誤分類"},
		"ending_judgment": {"candidate_id": "left_village", "confidence": 1.0, "reason": "誤候補", "epilogue": "不正な結末"}
	}
