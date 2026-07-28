extends SceneTree


# ==========================================================
# 外部シナリオ・コンテキスト選択・セーブロード統合テスト
# 新しいデータ境界が実行時にも成立することを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const CONTEXT_SELECTOR := preload("res://scripts/ContextSelector.gd")
const TEST_SLOT := "architecture_test"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	if scene.scenario_data.get("scenario", {}).get("id", "") != "gray_bell_village":
		fail("外部シナリオが読み込まれていません。")
		return
	if not scene.session.locations.has("old_bell_tower_ruins") or not scene.session.characters.has("mina"):
		fail("外部シナリオから場所または人物を構築できていません。")
		return

	var context: Dictionary = CONTEXT_SELECTOR.build_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"ミナに村のことを聞く"
	)
	var relevant_ids: Array = []
	for entity_value in context.get("relevant_entities", []):
		relevant_ids.append(str((entity_value as Dictionary).get("id", "")))
	if not relevant_ids.has("mina") or not relevant_ids.has("village_square"):
		fail("現在地と入力人物が関連コンテキストに入りません。")
		return
	if relevant_ids.size() >= (context.get("available_context_index", []) as Array).size():
		fail("関連情報が選別されず、全エンティティが詳細送信されています。")
		return

	scene.session.turn_count = 7
	scene.session.request_sequence = 11
	scene.session.set_flag("bell_incident_known", true)
	scene.session.current_location_id = "forest_entrance"
	# 現在地とは別の訪問履歴も保存し、初回・再訪描写の判定がロード後も続くか確認します。
	if not scene.session.visited_location_ids.has("inn"):
		scene.session.visited_location_ids.append("inn")
	scene.session.add_memory("統合テスト用の長期記憶")
	scene.session.memory_events.append({
		"id": "memory_architecture_test",
		"summary": "統合テスト用の構造化記憶",
		"location_id": "forest_entrance",
		"action_intent_id": "inspect_forest_path",
		"entity_ids": ["forest_entrance"],
		"semantic_tags": ["investigate"],
		"turn": 7
	})
	scene.session.scene_position = {
		"id": "forest_thicket",
		"label": "入口脇の茂み",
		"location_id": "forest_entrance",
		"entered_turn": 7
	}
	scene.session.ui_notifications.append({
		"request_id": "req_test",
		"type": "turn_rejected",
		"message": "統合テスト用のUI通知"
	})
	scene.session.append_log("narrator", "統合テスト用の描写")
	scene.session.dynamic_world["characters"].append({
		"id": "dyn_villager_test",
		"name": "テスト村人",
		"role": "村人",
		"profile": "統合テスト用の村人。",
		"summary": "保存と復元を確認する。",
		"available_location_ids": ["village_square"],
		"aliases": [],
		"tags": ["test"],
		"related_ids": ["village_square"],
		"knowledge_scope": [],
		"generated_turn": 7
	})

	if not scene.save_session_to_slot(TEST_SLOT, false):
		fail("セーブ処理に失敗しました。")
		return

	scene.session.turn_count = 0
	scene.session.request_sequence = 0
	scene.session.set_flag("bell_incident_known", false)
	scene.session.current_location_id = "village_square"
	scene.session.visited_location_ids = ["village_square"]
	scene.session.memory_log = []
	scene.session.memory_events = []
	scene.session.scene_position = {}
	scene.session.ui_notifications = []
	scene.session.dynamic_world["characters"] = []
	if not scene.load_session_from_slot(TEST_SLOT):
		fail("ロード処理に失敗しました。")
		return

	if scene.session.turn_count != 7:
		fail("turn_countを復元できていません。")
		return
	if scene.session.request_sequence != 11:
		fail("request_sequenceを復元できず、再試行の監査IDが重複する可能性があります。")
		return
	if not scene.session.get_flag("bell_incident_known"):
		fail("state_valuesを復元できていません。")
		return
	if scene.session.current_location_id != "forest_entrance":
		fail("current_location_idを復元できていません。")
		return
	if not scene.session.visited_location_ids.has("inn"):
		fail("visited_location_idsを復元できず、再訪描写の判定が失われました。")
		return
	if not scene.session.memory_log.has("統合テスト用の長期記憶"):
		fail("narrative_memoryを復元できていません。")
		return
	if scene.session.memory_events.is_empty():
		fail("構造化された長期記憶を復元できていません。")
		return
	if str(scene.session.scene_position.get("id", "")) != "forest_thicket":
		fail("場面内位置を復元できていません。")
		return
	if scene.session.ui_notifications.is_empty():
		fail("物語ログと分離したUI通知を復元できていません。")
		return
	if (scene.session.dynamic_world.get("characters", []) as Array).is_empty():
		fail("dynamic_worldを復元できていません。")
		return

	cleanup_test_slot()
	print("DATA_ARCHITECTURE_PASS")
	quit(0)


func cleanup_test_slot() -> void:
	var save_root := OS.get_environment("AI_STORY_SAVE_ROOT").strip_edges()
	if save_root.is_empty():
		save_root = "user://saves"
	var path := ProjectSettings.globalize_path("%s/%s" % [save_root, TEST_SLOT])
	var directory := DirAccess.open(path)
	if directory == null:
		return
	for file_name in directory.get_files():
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)


func fail(message: String) -> void:
	push_error("DATA_ARCHITECTURE_FAIL: %s" % message)
	cleanup_test_slot()
	quit(1)
