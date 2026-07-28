extends SceneTree


# ==========================================================
# 残存高優先度課題の統合回帰テスト
# 秘密情報、却下監査、通常UI、宿屋、地図導線をAPIなしで確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const CONTEXT_SELECTOR := preload("res://scripts/ContextSelector.gd")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await test_unrevealed_secrets_are_not_sent()
	await test_rejected_attempt_is_audited_without_context_pollution()
	await test_player_ui_hides_internal_values()
	await test_inn_has_a_real_talker()
	await test_watchtower_record_points_to_remaining_map()

	if findings.is_empty():
		print("HIGH_PRIORITY_REMAINING_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("HIGH_PRIORITY_REMAINING_FAIL: %s" % finding)
	quit(1)


# ----------------------------------------------------------
# 初期状態ではtruth全体、完全な儀式、未成立エンディングをAIへ送りません。
# ----------------------------------------------------------
func test_unrevealed_secrets_are_not_sent() -> void:
	var scene = await spawn_scene()
	var context: Dictionary = CONTEXT_SELECTOR.build_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"こんにちは"
	)
	var serialized := JSON.stringify(context)
	if serialized.contains("central_secret") or serialized.contains("濃霧の怪異を封じる装置"):
		findings.append("開始時のAIコンテキストへ中心秘密が含まれています。")
	if serialized.contains("銀鈴草を供え、封印修復の意思をもって鐘を三度鳴らす"):
		findings.append("開始時のAIコンテキストへ完全な儀式手順が含まれています。")
	for ending_value in context.get("relevant_endings", []):
		if str((ending_value as Dictionary).get("id", "")) not in ["left_village"]:
			findings.append("未成立エンディングが開始時からAIへ送られています。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 却下入力は物語ログへ追加せず、request_id付き監査だけへ保存します。
# ----------------------------------------------------------
func test_rejected_attempt_is_audited_without_context_pollution() -> void:
	var scene = await spawn_scene()
	var start_transcript_size: int = scene.session.transcript.size()
	var rejected := build_payload("none", "")
	rejected["unknown_root_field"] = true
	if scene.handle_director_payload(rejected, "却下される入力", "talk"):
		findings.append("未知ルート項目を持つ提案が採用されました。")
	for index in range(start_transcript_size, scene.session.transcript.size()):
		var entry = scene.session.transcript[index]
		if str(entry.speaker).begins_with("player") or str(entry.text).contains("unknown_root_field"):
			findings.append("却下入力または内部エラーが物語ログへ混入しました。")
	if scene.session.turn_events.is_empty():
		findings.append("却下ターンの監査履歴が保存されません。")
	else:
		var event := scene.session.turn_events[-1] as Dictionary
		if str(event.get("status", "")) != "rejected" or not str(event.get("request_id", "")).begins_with("req_"):
			findings.append("却下監査にstatusまたはrequest_idがありません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 通常画面ではフラグ・AI JSON・場所IDを隠し、切替時だけ再表示します。
# ----------------------------------------------------------
func test_player_ui_hides_internal_values() -> void:
	var scene = await spawn_scene()
	if scene.flag_list.visible or scene.debug_label.visible:
		findings.append("通常プレイ開始時に内部フラグまたはAI JSONが表示されています。")
	if scene.location_list.get_item_text(0).contains("["):
		findings.append("通常プレイの場所一覧へ内部location IDが表示されています。")
	scene.debug_toggle_button.button_pressed = true
	scene._on_debug_toggle_pressed()
	if not scene.flag_list.visible or not scene.debug_label.visible:
		findings.append("デバッグ表示へ切り替えても内部情報を確認できません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 宿屋へ移動した時に宿主エナが正式な会話相手として選ばれるか確認します。
# ----------------------------------------------------------
func test_inn_has_a_real_talker() -> void:
	var scene = await spawn_scene()
	scene.move_player_to_location(scene.session.locations["inn"])
	if scene.session.selected_character_id != "ena":
		findings.append("宿屋に固定会話相手エナが配置されていません。")
	var context: Dictionary = CONTEXT_SELECTOR.build_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"ハルと鐘の噂について教えて"
	)
	var intent_ids: Array = []
	for intent_value in context.get("available_action_intents", []):
		intent_ids.append(str((intent_value as Dictionary).get("id", "")))
	if not intent_ids.has("ask_inn_rumor"):
		findings.append("宿屋で鐘の事件を認知する会話意図が利用できません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 記録を一件見つけたあと、同じ箱に残る古い地図の存在をシステムが示します。
# ----------------------------------------------------------
func test_watchtower_record_points_to_remaining_map() -> void:
	var scene = await spawn_scene()
	scene.session.current_location_id = "frontier_outpost_gate"
	scene.session.selected_character_id = ""
	var payload := build_payload("inspect_haru_record", "ハルの記録を見つけた。")
	payload["state_updates"]["flags"] = [{"id": "found_haru_record", "value": true, "reason": "保管箱を調べたため"}]
	if not scene.handle_director_payload(payload, "保管箱を詳しく調べる", "act"):
		findings.append("ハルの記録発見提案が拒否されました。")
	var found_followup := false
	for entry in scene.session.transcript:
		if str(entry.text).contains("折り畳まれた紙束"):
			found_followup = true
			break
	if not found_followup:
		findings.append("記録発見後に古い地図へつながる案内が表示されません。")
	await destroy_scene(scene)


func build_payload(intent_id: String, narration: String) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": ""},
		"narration": narration,
		"state_updates": {"summary": "", "flags": [], "inventory_add": [], "inventory_remove": [], "memory_log_add": [], "selected_character_id": "", "requested_location_id": "", "location_updates": []},
		"world_updates": {"characters_add": [], "facts_add": []},
		"action_interpretation": {"intent_id": intent_id, "confidence": 1.0, "reason": "回帰テスト", "execution_state": "attempted", "target_ids": [], "parameters": {}},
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
