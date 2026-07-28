extends SceneTree


# ==========================================================
# 高優先度20件の統合回帰テスト
# 入力モード、広い探索、表記揺れ、移動の決定性、儀式消費をまとめて検証します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const ContextSelectorScript = preload("res://scripts/ContextSelector.gd")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await test_mode_and_movement_normalization()
	await test_broad_discovery_and_negation()
	await test_clue_split_and_context_selection()
	await test_ritual_transaction()
	await test_action_mode_movement_guidance()
	if findings.is_empty():
		print("PRIORITY_20_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("PRIORITY_20_FAIL: %s" % finding)
	quit(1)


func test_mode_and_movement_normalization() -> void:
	var scene = await spawn_scene()
	if scene.ACTION_MODES.has("inspect") or scene.action_mode_buttons.has("inspect"):
		findings.append("調査モードが行動モードへ統合されていません。")
	var payload := build_payload("emergent_action", "ミナが道を示した。")
	payload["state_updates"]["requested_location_id"] = "inn"
	payload["state_updates"]["memory_log_add"] = ["宿屋へ移動した。"]
	if not scene.handle_director_payload(payload, "宿屋へ行く", "move"):
		findings.append("移動モードのemergent_action混入を正規化できません。")
	elif scene.session.current_location_id != "inn":
		findings.append("入力文から移動先を確定できません。")
	elif scene.session.last_action_intent_id != "move_to_location":
		findings.append("移動専用意図へ固定されていません。")
	elif scene.session.memory_log.has("宿屋へ移動した。"):
		findings.append("移動時の不要な長期記憶が保存されました。")
	var movement_narration_found := false
	for entry in scene.session.transcript:
		if entry.speaker == "narrator" and str(entry.text).contains("宿屋"):
			movement_narration_found = true
	if not movement_narration_found:
		findings.append("移動描写が会話相手の発言として表示されました。")
	await destroy_scene(scene)


func test_broad_discovery_and_negation() -> void:
	var broad_scene = await spawn_scene()
	broad_scene.session.current_location_id = "frontier_outpost_gate"
	var broad := build_payload("inspect_haru_record", "保管箱の書類を調べた。")
	broad["state_updates"]["flags"] = [{"id": "found_haru_record", "value": true, "reason": "保管庫を広く探索した"}]
	if not broad_scene.handle_director_payload(broad, "保管庫の中に何があるか探索する", "act") or not broad_scene.session.get_flag("found_haru_record"):
		findings.append("固有名なしの広い探索から手掛かりを発見できません。")
	await destroy_scene(broad_scene)

	var question_scene = await spawn_scene()
	question_scene.session.current_location_id = "frontier_outpost_gate"
	var question := build_payload("inspect_haru_record", "書類を見つけた。")
	question["state_updates"]["flags"] = [{"id": "found_haru_record", "value": true, "reason": "探索結果"}]
	if not question_scene.handle_director_payload(question, "有用な情報を持つ書類がないか捜す", "act"):
		findings.append("『ないか捜す』を否定文として誤判定しました。")
	await destroy_scene(question_scene)

	var denial_scene = await spawn_scene()
	denial_scene.session.current_location_id = "frontier_outpost_gate"
	var denied := build_payload("inspect_old_map", "地図を見つけた。")
	denied["state_updates"]["flags"] = [{"id": "found_old_map", "value": true, "reason": "誤分類"}]
	denied["state_updates"]["inventory_add"] = ["古い地図"]
	if denial_scene.handle_director_payload(denied, "地図は探さない", "act"):
		findings.append("明示的な否定行動が成立しました。")
	await destroy_scene(denial_scene)


func test_clue_split_and_context_selection() -> void:
	var scene = await spawn_scene()
	scene.session.current_location_id = "cave_entrance"
	scene.session.set_flag("found_offering_altar", true)
	var inscription := build_payload("read_altar_inscription", "碑文から銀鈴草が供物だと分かった。")
	inscription["state_updates"]["flags"] = [
		{"id": "learned_silver_bell_herb", "value": true, "reason": "碑文"},
		{"id": "learned_ritual", "value": true, "reason": "AIの過剰提案"}
	]
	if not scene.handle_director_payload(inscription, "供物台の文字を読む", "act"):
		findings.append("碑文の正しい手掛かりまで過剰提案と一緒に却下されました。")
	elif not scene.session.get_flag("learned_silver_bell_herb") or scene.session.get_flag("learned_ritual"):
		findings.append("碑文と完全な儀式手順の段階分離に失敗しました。")

	var context: Dictionary = ContextSelectorScript.build_context(scene.scenario_data, scene.session.to_state_snapshot(), [], "act", "洞窟内を探索する")
	var available_ids: Array = []
	for intent_value in context.get("available_action_intents", []):
		available_ids.append(str((intent_value as Dictionary).get("id", "")))
	if not available_ids.has("collect_silver_bell_herb"):
		findings.append("現在地と前提状態から実行可能意図を選択できません。")
	var object_found := false
	for entity_value in context.get("relevant_entities", []):
		if str((entity_value as Dictionary).get("id", "")) == "offering_altar":
			object_found = true
	if not object_found:
		findings.append("現在地の固定ストーリー物体がAIコンテキストに入りません。")
	await destroy_scene(scene)


func test_ritual_transaction() -> void:
	var scene = await spawn_scene()
	scene.session.current_location_id = "old_bell_tower_ruins"
	for state_id in ["bell_incident_known", "learned_ritual", "obtained_silver_bell_herb", "entered_bell_tower"]:
		scene.session.set_flag(state_id, true)
	scene.session.inventory.append("銀鈴草")
	var ritual := build_payload("ring_bell_three_times_with_herb", "銀鈴草を供え、鐘を三回ならした。")
	ritual["ending_judgment"] = {"candidate_id": "seal_repaired", "confidence": 1.0, "reason": "儀式の意味判断", "epilogue": ""}
	if not scene.handle_director_payload(ritual, "銀鈴草を供えてかねを三回ならす", "act"):
		findings.append("自然な表記の封印儀式が成立しません。")
	elif scene.session.ending_id != "seal_repaired":
		findings.append("儀式意図から封印修復エンドを確定できません。")
	elif scene.session.inventory_has("銀鈴草"):
		findings.append("儀式で銀鈴草が消費されません。")
	await destroy_scene(scene)


func test_action_mode_movement_guidance() -> void:
	var scene = await spawn_scene()
	scene.set_action_mode("act")
	scene.input_line.text = "宿屋へ行く"
	await scene._on_send_pressed()
	if scene.current_action_mode != "act" or scene.input_line.text != "宿屋へ行く":
		findings.append("行動モードの移動文で、プレイヤーのモード選択または入力が勝手に変更されました。")
	if not scene.status_label.text.contains("「移動」を選んで"):
		findings.append("行動モードでは正式移動できないことを明示案内できません。")
	if not scene.validation_errors_are_repairable(["assistant_replyに未知の項目があります。"]):
		findings.append("形式エラーが自動修正対象になりません。")
	if scene.validation_errors_are_repairable(["必要状態 `learned_ritual` が未成立です。"]):
		findings.append("プレイヤー側の前提不足までAI再問い合わせ対象になっています。")
	await destroy_scene(scene)


func build_payload(intent_id: String, reply_text: String) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": reply_text},
		"narration": "",
		"state_updates": {"summary": "", "flags": [], "inventory_add": [], "inventory_remove": [], "memory_log_add": [], "selected_character_id": "", "requested_location_id": "", "location_updates": []},
		"world_updates": {"characters_add": [], "facts_add": []},
		"action_interpretation": {"intent_id": intent_id, "confidence": 1.0, "reason": "priority test", "execution_state": "attempted", "target_ids": [], "parameters": {}},
		"ending_judgment": {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
	}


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
