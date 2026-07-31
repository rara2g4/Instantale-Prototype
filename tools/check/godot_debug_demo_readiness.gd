extends SceneTree


# ==========================================================
# デモ出荷向け回帰テスト
# 今回追加した自由行動・動的世界・意味判定・永続化の境界をまとめて検証します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const ContextSelectorScript = preload("res://scripts/ContextSelector.gd")
const ScenarioLoaderScript = preload("res://scripts/ScenarioLoader.gd")
const SaveManagerScript = preload("res://scripts/SaveManager.gd")
const TEST_SLOT := "demo_readiness"

var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await test_dynamic_world_and_memory()
	await test_semantic_ending_and_negation()
	await test_time_and_inventory_consumption()
	await test_context_and_schema_guards()
	await test_incremental_save_and_layout()
	await test_input_and_nested_type_limits()
	cleanup_test_slot()
	if findings.is_empty():
		print("DEMO_READINESS_PASS")
		quit(0)
		return
	for finding in findings:
		print("DEMO_READINESS_FAIL: %s" % finding)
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


func test_dynamic_world_and_memory() -> void:
	# ----------------------------------------------------------
	# 想定外の自由行動が長期記憶へ残り、許可されたモブだけが現在地へ追加されることを確認します。
	# ----------------------------------------------------------

	var scene := await spawn_scene()
	var payload := build_payload("emergent_action", "広場の荷車を直し、持ち主に感謝された。")
	payload["state_updates"]["memory_log_add"] = ["広場の荷車を修理し、村人から信頼を得た。"]
	payload["world_updates"] = {
		"characters_add": [{
			"id": "dyn_cart_owner",
			"name": "荷車の持ち主",
			"role": "村人",
			"profile": "広場で荷車を使う村人。",
			"summary": "荷車を直してもらった。",
			"location_id": "village_square",
			"aliases": [],
			"tags": ["village"],
			"related_ids": ["village_square"],
			"knowledge_scope": ["村の日常"]
		}],
		"locations_add": [],
		"rumors_add": [],
		"facts_add": []
	}
	if not scene.handle_director_payload(payload, "壊れた荷車を直して持ち主に返す", "act"):
		add_finding("検証可能な自由行動が受理されませんでした。")
	elif not scene.session.characters.has("dyn_cart_owner"):
		add_finding("動的人物が正式人物一覧へ登録されませんでした。")
	elif not scene.session.memory_log.has("広場の荷車を修理し、村人から信頼を得た。"):
		add_finding("自由行動の長期記憶が保存されませんでした。")

	var collision := build_payload("emergent_action", "偽のミナを追加する。")
	collision["world_updates"] = {
		"characters_add": [{"id": "mina", "name": "偽ミナ", "role": "村人", "profile": "偽物", "summary": "", "location_id": "village_square", "aliases": [], "tags": [], "related_ids": [], "knowledge_scope": []}],
		"facts_add": []
	}
	if scene.handle_director_payload(collision, "新しい村人と話す", "talk"):
		add_finding("主要人物と衝突する動的IDが受理されました。")

	var forbidden_role := build_payload("emergent_action", "新しい村長が現れた。")
	forbidden_role["world_updates"] = {
		"characters_add": [{"id": "dyn_new_mayor", "name": "偽村長", "role": "村長", "profile": "禁止役割", "summary": "", "location_id": "village_square", "aliases": [], "tags": [], "related_ids": [], "knowledge_scope": []}],
		"facts_add": []
	}
	if scene.handle_director_payload(forbidden_role, "新しい村長と話す", "talk"):
		add_finding("禁止役割の動的人物が受理されました。")
	await destroy_scene(scene)


func test_semantic_ending_and_negation() -> void:
	# ----------------------------------------------------------
	# hard requirementsだけでは終了せず、AIの意味候補が一致した時だけ結末へ進むことを確認します。
	# ----------------------------------------------------------

	var scene := await spawn_scene()
	scene.session.current_location_id = "old_bell_tower_ruins"
	for state_id in ["bell_incident_known", "learned_ritual", "obtained_silver_bell_herb", "entered_bell_tower"]:
		scene.session.set_flag(state_id, true)
	scene.session.inventory.append("銀鈴草")
	var ritual := build_payload("ring_bell_three_times_with_herb", "銀鈴草を供え、鐘を三度鳴らした。")
	ritual["ending_judgment"] = {"candidate_id": "seal_repaired", "confidence": 1.0, "reason": "儀式の意味判断", "epilogue": ""}
	if not scene.handle_director_payload(ritual, "銀鈴草を供えて鐘を三度鳴らし封印を修復する", "act"):
		add_finding("専用意図の儀式ターンが拒否されました。")
	elif scene.session.ending_id != "seal_repaired":
		add_finding("専用意図と構造条件が一致しても封印修復エンドになりませんでした。")
	elif scene.session.inventory_has("銀鈴草"):
		add_finding("供えた銀鈴草が所持品へ残りました。")
	await destroy_scene(scene)

	var negation_scene := await spawn_scene()
	negation_scene.session.current_location_id = "frontier_outpost_gate"
	var negated := build_payload("inspect_old_map", "地図は探さない。")
	negated["state_updates"]["flags"] = [{"id": "found_old_map", "value": true, "reason": "誤分類"}]
	negated["state_updates"]["inventory_add"] = ["古い地図"]
	if negation_scene.handle_director_payload(negated, "地図は探さない", "inspect") or negation_scene.session.get_flag("found_old_map"):
		add_finding("否定文から地図取得が成立しました。")
	await destroy_scene(negation_scene)


func test_time_and_inventory_consumption() -> void:
	var scene := await spawn_scene()
	var midnight := build_payload("wait_until_midnight", "真夜中まで待った。")
	if not scene.handle_director_payload(midnight, "真夜中まで待つ", "act") or not scene.session.get_flag("is_midnight"):
		add_finding("真夜中への時刻更新に失敗しました。")
	var morning := build_payload("wait_until_morning", "朝を迎えた。")
	if not scene.handle_director_payload(morning, "朝まで休んで待つ", "act") or scene.session.get_flag("is_midnight"):
		add_finding("朝を迎えてもis_midnightが解除されませんでした。")

	scene.session.set_flag("obtained_silver_bell_herb", true)
	scene.sync_inventory_state_links()
	scene.session.inventory.erase("銀鈴草")
	scene.sync_inventory_state_links()
	if scene.session.inventory_has("銀鈴草"):
		add_finding("消費した銀鈴草が入手済みフラグから復活しました。")
	await destroy_scene(scene)


func test_context_and_schema_guards() -> void:
	var scene := await spawn_scene()
	for index in range(20):
		scene.session.add_memory("一般記憶%s" % index)
	scene.session.add_memory("青い風車の前でエナと再会を約束した。")
	for index in range(20):
		scene.session.add_memory("後続記憶%s" % index)
	var context: Dictionary = ContextSelectorScript.build_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"青い風車での約束を思い出す"
	)
	if not (context.get("recent_memory", []) as Array).has("青い風車の前でエナと再会を約束した。"):
		add_finding("古い関連記憶がコンテキストへ再取得されませんでした。")
	var unknown_request := {"context_request": {"required_ids": ["not_exists"], "reason": "test"}}
	if bool(ContextSelectorScript.validate_context_request(unknown_request, context).get("ok", false)):
		add_finding("未知IDの追加情報要求が受理されました。")

	var broken_scenario: Dictionary = scene.scenario_data.duplicate(true)
	broken_scenario["location_access_rules"][0]["known_when"] = {"all_state_ids": ["unknown_state"]}
	if ScenarioLoaderScript.validate_scenario(broken_scenario).is_empty():
		add_finding("アクセス条件内の未知state参照を検出できませんでした。")
	await destroy_scene(scene)


func test_incremental_save_and_layout() -> void:
	var scene := await spawn_scene()
	cleanup_test_slot()
	scene.session.append_log("narrator", "増分保存1")
	if not scene.save_session_to_slot(TEST_SLOT, false):
		add_finding("第1チェックポイントを保存できませんでした。")
	scene.session.append_log("narrator", "増分保存2")
	if not scene.save_session_to_slot(TEST_SLOT, false):
		add_finding("第2チェックポイントを保存できませんでした。")
	var loaded: Dictionary = SaveManagerScript.load_bundle(TEST_SLOT)
	if not bool(loaded.get("ok", false)):
		add_finding("チェックポイントセーブをロードできませんでした: %s" % loaded.get("message", ""))
	else:
		var manifest := loaded.get("manifest", {}) as Dictionary
		if int(manifest.get("save_format_version", 0)) != 2 or int(manifest.get("checkpoint_sequence", 0)) != 2:
			add_finding("増分セーブのmanifest世代が不正です。")
		if (loaded.get("transcript", []) as Array).size() != scene.session.transcript.size():
			add_finding("増分セーブから全文ログを復元できませんでした。")

	scene.size = Vector2(900, 650)
	scene.layout_main_panels()
	if scene.left_panel.position.x + scene.left_panel.size.x > scene.center_panel.position.x + 0.1:
		add_finding("900px幅で左・中央パネルが重なります。")
	if scene.center_panel.position.x + scene.center_panel.size.x > scene.right_panel.position.x + 0.1:
		add_finding("900px幅で中央・右パネルが重なります。")
	if scene.right_panel.position.x + scene.right_panel.size.x > scene.size.x + 0.1:
		add_finding("900px幅で右パネルが画面外へ出ます。")
	await destroy_scene(scene)


func test_input_and_nested_type_limits() -> void:
	var scene := await spawn_scene()
	var transcript_count: int = scene.session.transcript.size()
	scene.input_line.text = "a".repeat(4001)
	await scene._on_send_pressed()
	if scene.session.transcript.size() != transcript_count:
		add_finding("文字数上限を超えた入力が進行ログへ追加されました。")

	var malformed := build_payload("none", "")
	malformed["assistant_reply"]["text"] = {"unexpected": true}
	if scene.handle_director_payload(malformed, "こんにちは", "talk"):
		add_finding("assistant_reply.textの不正な型が受理されました。")
	await destroy_scene(scene)


func build_payload(intent_id: String, reply_text: String) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": reply_text},
		"narration": "",
		"state_updates": {
			"summary": "",
			"flags": [],
			"inventory_add": [],
			"inventory_remove": [],
			"memory_log_add": [],
			"selected_character_id": "",
			"requested_location_id": "",
			"location_updates": []
		},
		"world_updates": {"characters_add": [], "facts_add": []},
		"action_interpretation": {"intent_id": intent_id, "confidence": 1.0, "reason": "demo test"},
		"ending_judgment": {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
	}


func cleanup_test_slot() -> void:
	var slot_path := ProjectSettings.globalize_path("%s/%s" % [SaveManagerScript.get_save_root(), TEST_SLOT])
	_remove_tree(slot_path)


func _remove_tree(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		return
	for child_directory in directory.get_directories():
		_remove_tree(path.path_join(child_directory))
	for file_name in directory.get_files():
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)


func add_finding(message: String) -> void:
	if not findings.has(message):
		findings.append(message)
