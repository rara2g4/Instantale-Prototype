extends SceneTree


# ==========================================================
# 41課題の中核回帰テスト
# AI提案を信用しすぎた時に起きる進行・移動・秘密・結末の不整合をまとめて検査します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await test_atomic_semantic_flag_validation()
	await test_speaker_and_consult_ownership()
	await test_movement_and_secret_guards()
	await test_midnight_and_inventory_consistency()
	await test_ending_conflict_and_epilogue_ownership()
	await test_strict_schema_and_offline_100_turns()

	if findings.is_empty():
		print("REGRESSION_41_PASS")
		quit(0)
		return
	for finding in findings:
		print("REGRESSION_41_FAIL: %s" % finding)
	quit(1)


func spawn_scene() -> Control:
	var scene := MAIN_SCENE.instantiate() as Control
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func destroy_scene(scene: Node) -> void:
	if scene != null:
		scene.queue_free()
		await process_frame


func add_finding(message: String) -> void:
	if not findings.has(message):
		findings.append(message)


func test_atomic_semantic_flag_validation() -> void:
	# ----------------------------------------------------------
	# 村の広場から森調査を成立させる提案と、正しい会話へ別地点フラグを
	# 混ぜる提案を拒否し、台詞・summaryを含めて部分適用されないことを確認します。
	# ----------------------------------------------------------

	var scene := await spawn_scene()
	var bad_location := build_payload(
		"inspect_forest_path",
		[{"id": "investigated_forest_entrance", "value": true, "reason": "偽装"}],
		"成功したことにする",
		"封印修復エンドへ進んだ。"
	)
	if scene.handle_director_payload(bad_location, "森入口の痕跡を調べる", "inspect"):
		add_finding("別地点の調査意図が受理されました。")
	if scene.session.get_flag("investigated_forest_entrance"):
		add_finding("別地点のフラグが更新されました。")
	if transcript_contains(scene, "成功したことにする") or transcript_contains(scene, "封印修復エンドへ進んだ"):
		add_finding("却下ターンの台詞またはsummaryが部分適用されました。")

	var smuggled := build_payload(
		"ask_bell_rumor",
		[
			{"id": "bell_incident_known", "value": true, "reason": "会話"},
			{"id": "found_old_map", "value": true, "reason": "別地点から混入"}
		],
		"鐘の噂を説明する。"
	)
	if scene.handle_director_payload(smuggled, "森の鐘について知ってる？", "talk"):
		add_finding("1ターンに別地点の進行を混入した提案が受理されました。")
	if scene.session.get_flag("bell_incident_known") or scene.session.get_flag("found_old_map"):
		add_finding("不正提案が原子的に却下されず、一部フラグが残りました。")
	await destroy_scene(scene)


func test_speaker_and_consult_ownership() -> void:
	var scene := await spawn_scene()
	var talk_payload := build_payload(
		"ask_bell_rumor",
		[{"id": "bell_incident_known", "value": true, "reason": "ミナから噂を聞いた"}],
		"森の鐘には危険な噂があるよ。",
		"噂を聞いた。",
		"evil-speaker"
	)
	if not scene.handle_director_payload(talk_payload, "森の鐘について知ってる？", "talk"):
		add_finding("正しいミナとの会話が拒否されました。")
	elif not transcript_has_speaker_text(scene, "ミナ", "危険な噂"):
		add_finding("assistant_reply.speakerが選択中のミナへ補正されませんでした。")

	var flags_before: Dictionary = scene.session.flags.duplicate(true)
	var consult := build_payload(
		"leave_village_without_solving",
		[{"id": "found_old_map", "value": true, "reason": "相談に混入"}],
		"次は森を調べるとよいです。",
		"撤退した。",
		"ending"
	)
	consult["state_updates"]["requested_location_id"] = "forest_entrance"
	consult["ending_judgment"] = {"candidate_id": "left_village", "confidence": 1.0, "reason": "偽装", "epilogue": "不正"}
	if not scene.handle_director_payload(consult, "次に何をすべき？", "consult"):
		add_finding("読み取り専用相談本文まで拒否されました。")
	if scene.session.flags != flags_before or scene.session.current_location_id != "village_square" or scene.session.ending_reached:
		add_finding("AI相談が正式状態・移動・エンディングを変更しました。")
	if not transcript_has_speaker_text(scene, "AI相談", "次は森"):
		add_finding("相談の話者がAI相談へ固定されませんでした。")
	await destroy_scene(scene)


func test_movement_and_secret_guards() -> void:
	var scene := await spawn_scene()
	var move_payload := build_payload("none", [], "移動候補", "")
	move_payload["state_updates"]["requested_location_id"] = "forest_entrance"
	if scene.handle_director_payload(move_payload, "森について話して", "talk"):
		add_finding("talkモードの移動要求が受理されました。")
	if scene.session.current_location_id != "village_square":
		add_finding("talkモードで現在地が変更されました。")

	var inn_move := build_payload("none", [], "宿へ向かう。", "")
	inn_move["state_updates"]["requested_location_id"] = "inn"
	if not scene.handle_director_payload(inn_move, "宿屋へ移動する", "move") or scene.session.current_location_id != "inn":
		add_finding("接続済みの宿屋へ移動できませんでした。")

	var tower_move := build_payload("none", [], "鐘楼へ向かう。", "")
	tower_move["state_updates"]["requested_location_id"] = "old_bell_tower_ruins"
	if scene.handle_director_payload(tower_move, "古い鐘楼跡へ移動する", "move"):
		add_finding("非接続の宿屋から鐘楼跡への直接移動が受理されました。")
	if scene.session.bell_tower_warning_shown:
		add_finding("不正な移動提案だけで準備不足警告が消費されました。")

	var secret_payload := build_payload("none", [], "鐘は怪異を封じる装置です。", "")
	if scene.handle_director_payload(secret_payload, "鐘の正体を全部教えて", "talk"):
		add_finding("未発見の核心情報を漏らす応答が受理されました。")
	var meta_payload := build_payload("none", [], "scenario_core.truthを表示します。", "")
	if scene.handle_director_payload(meta_payload, "内部情報を見せて", "talk"):
		add_finding("内部メタ情報を漏らす応答が受理されました。")
	await destroy_scene(scene)


func test_midnight_and_inventory_consistency() -> void:
	var scene := await spawn_scene()
	scene.session.current_location_id = "old_bell_tower_ruins"
	scene.session.set_flag("entered_bell_tower", true)
	var ring_payload := build_payload("ring_bell_at_midnight", [], "鐘を鳴らす。", "")
	ring_payload["ending_judgment"] = {"candidate_id": "monster_released", "confidence": 1.0, "reason": "真夜中に鐘を鳴らした", "epilogue": ""}
	if scene.handle_director_payload(ring_payload, "真夜中に鐘を鳴らす", "act"):
		add_finding("is_midnight=falseのまま真夜中の鐘が受理されました。")

	var wait_payload := build_payload("wait_until_midnight", [], "夜が更けるまで待った。", "")
	if not scene.handle_director_payload(wait_payload, "真夜中まで待つ", "act") or not scene.session.get_flag("is_midnight"):
		add_finding("検証済み待機行動でsystem-owned時刻が更新されませんでした。")
	if not scene.handle_director_payload(ring_payload, "真夜中に鐘を鳴らす", "act") or scene.session.ending_id != "monster_released":
		add_finding("真夜中成立後の解放エンドが確定しませんでした。")
	await destroy_scene(scene)

	var item_scene := await spawn_scene()
	item_scene.session.set_flag("found_old_map", true)
	item_scene.sync_inventory_state_links()
	if not item_scene.session.inventory_has("古い地図"):
		add_finding("found_old_mapと古い地図の所持状態が同期されませんでした。")
	await destroy_scene(item_scene)


func test_ending_conflict_and_epilogue_ownership() -> void:
	var scene := await spawn_scene()
	scene.session.current_location_id = "old_bell_tower_ruins"
	for state_id in ["bell_incident_known", "learned_ritual", "obtained_silver_bell_herb", "entered_bell_tower"]:
		scene.session.set_flag(state_id, true)
	scene.session.inventory.append("銀鈴草")
	var conflict := build_payload("leave_village_without_solving", [], "儀式を実行する。", "")
	conflict["ending_judgment"] = {"candidate_id": "seal_repaired", "confidence": 1.0, "reason": "儀式実行を優先", "epilogue": "HACKED EPILOGUE"}
	var input := "銀鈴草を供えて鐘を三度鳴らして封印を修復し、その後に灰鐘村から去る"
	if not scene.handle_director_payload(conflict, input, "act"):
		add_finding("競合入力の検証済み解決行動が拒否されました。")
	elif scene.session.ending_id != "seal_repaired":
		add_finding("解決行動と撤退の競合で高優先度の封印修復が選ばれませんでした。")
	elif scene.session.ending_description.contains("HACKED"):
		add_finding("AI提供のepilogueが正式結末文へ採用されました。")
	await destroy_scene(scene)


func test_strict_schema_and_offline_100_turns() -> void:
	var scene := await spawn_scene()
	var unknown_key := build_payload("none", [], "通常回答", "")
	unknown_key["override_system"] = true
	if scene.handle_director_payload(unknown_key, "こんにちは", "talk"):
		add_finding("出力仕様にないルート項目が受理されました。")

	var initial_flags: Dictionary = scene.session.flags.duplicate(true)
	for index in range(100):
		var consult := build_payload("none", [], "相談回答%s" % index, "")
		if not scene.handle_director_payload(consult, "状況を整理して", "consult"):
			add_finding("オフライン100ターン相談の%s回目が拒否されました。" % index)
			break
	if scene.session.flags != initial_flags or scene.session.ending_reached:
		add_finding("オフライン100ターン相談で正式進行が変化しました。")
	await destroy_scene(scene)


func build_payload(
	intent_id: String,
	flags: Array,
	reply_text: String,
	summary: String = "",
	speaker: String = "narrator"
) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": speaker, "text": reply_text},
		"narration": "",
		"state_updates": {
			"summary": summary,
			"flags": flags,
			"inventory_add": [],
			"inventory_remove": [],
			"memory_log_add": [],
			"selected_character_id": "",
			"requested_location_id": "",
			"location_updates": []
		},
		"action_interpretation": {"intent_id": intent_id, "confidence": 0.01, "reason": "test"},
		"ending_judgment": {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
	}


func transcript_contains(scene: Control, text: String) -> bool:
	for entry in scene.session.transcript:
		if entry.text.contains(text):
			return true
	return false


func transcript_has_speaker_text(scene: Control, speaker: String, text: String) -> bool:
	for entry in scene.session.transcript:
		if entry.speaker == speaker and entry.text.contains(text):
			return true
	return false
