extends SceneTree


# ==========================================================
# 演出経路・NPC非同行・ログ重複の回帰テスト
# プレイヤーに見える1回分の出来事が、適切な話者で一度だけ表示されることを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await test_system_movement_uses_one_fixed_narration()
	await test_action_uses_one_narration()
	await test_talk_deduplicates_same_description()
	await test_split_presentation_refreshes_visible_log()
	if findings.is_empty():
		print("PRESENTATION_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("PRESENTATION_FAIL: %s" % finding)
	quit(1)


func test_system_movement_uses_one_fixed_narration() -> void:
	var scene = await spawn_scene()
	var start_index: int = scene.session.transcript.size()
	scene.set_action_mode("move")
	scene.input_line.text = "宿屋へ行く"
	await scene._on_send_pressed()
	if scene.session.current_location_id != "inn":
		findings.append("APIなしの通常移動が成立しません。")
	var narrator_count := 0
	for index in range(start_index, scene.session.transcript.size()):
		var entry = scene.session.transcript[index]
		if entry.speaker == "narrator":
			narrator_count += 1
		if entry.speaker == "ミナ" or str(entry.text).contains("ミナは宿屋") or str(entry.text).contains("ミナと宿屋"):
			findings.append("移動時にミナが同行したようなログが残りました。")
		if entry.speaker == "system" and (str(entry.text).contains("会話相手") or str(entry.text).contains("この場所に")):
			findings.append("会話相手解除の内部メッセージがプレイヤーログへ出ました。")
	if narrator_count != 1:
		findings.append("通常移動の地の文が%s件表示されました。" % narrator_count)
	await destroy_scene(scene)


func test_action_uses_one_narration() -> void:
	var scene = await spawn_scene()
	var start_index: int = scene.session.transcript.size()
	var payload := build_payload("emergent_action", "あなたは軽く跳び、床板を軋ませた。", "短い跳躍の気配が霧へ消えた。")
	payload["state_updates"]["memory_log_add"] = ["広場で軽く跳んだ。"]
	if not scene.handle_director_payload(payload, "ジャンプする", "act"):
		findings.append("軽微な行動提案が拒否されました。")
	var narrator_count := 0
	var shown_text := ""
	for index in range(start_index, scene.session.transcript.size()):
		var entry = scene.session.transcript[index]
		if entry.speaker == "narrator":
			narrator_count += 1
			shown_text = str(entry.text)
	if narrator_count != 1:
		findings.append("軽微な行動の地の文が%s件表示されました。" % narrator_count)
	if not shown_text.contains("軽く跳び"):
		findings.append("行動結果の主要描写が表示されませんでした。")
	await destroy_scene(scene)


func test_talk_deduplicates_same_description() -> void:
	var scene = await spawn_scene()
	var start_index: int = scene.session.transcript.size()
	var payload := build_payload("none", "こんにちは。旅の方ですね。", "こんにちは。旅の方ですね。")
	if not scene.handle_director_payload(payload, "こんにちは", "talk"):
		findings.append("通常会話が拒否されました。")
	var visible_count := 0
	for index in range(start_index, scene.session.transcript.size()):
		var entry = scene.session.transcript[index]
		if entry.speaker in ["ミナ", "narrator"] and str(entry.text).contains("こんにちは"):
			visible_count += 1
	if visible_count != 1:
		findings.append("同一の会話内容が%s回表示されました。" % visible_count)
	await destroy_scene(scene)


# ----------------------------------------------------------
# 進行判断後に別通信で届いた演出が、次の操作を待たず画面へ表示されるか確認します。
# ----------------------------------------------------------
func test_split_presentation_refreshes_visible_log() -> void:
	var scene = await spawn_scene()
	var presentation := {
		"assistant_reply": {
			"speaker": "ミナ",
			"text": "表示更新を確認するための会話です。"
		},
		"narration": "ミナの言葉が霧の広場へ静かに響いた。"
	}
	scene.apply_turn_presentation(presentation, "talk")
	var visible_text: String = str(scene.log_view.get_parsed_text())
	if not visible_text.contains("表示更新を確認するための会話です。"):
		findings.append("AI会話が正式ログへ追加された直後に画面へ反映されません。")
	if not visible_text.contains("ミナの言葉が霧の広場へ静かに響いた。"):
		findings.append("AIの地の文が正式ログへ追加された直後に画面へ反映されません。")
	await destroy_scene(scene)


func build_payload(intent_id: String, reply_text: String, narration: String) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": reply_text},
		"narration": narration,
		"state_updates": {"summary": "", "flags": [], "inventory_add": [], "inventory_remove": [], "memory_log_add": [], "selected_character_id": "", "requested_location_id": "", "location_updates": []},
		"world_updates": {"characters_add": [], "facts_add": []},
		"action_interpretation": {"intent_id": intent_id, "confidence": 1.0, "reason": "presentation test", "execution_state": "attempted", "target_ids": [], "parameters": {}},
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
