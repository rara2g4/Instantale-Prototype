extends SceneTree


# ==========================================================
# 変更不可シナリオ台帳と可変ランタイム状態の回帰テスト
# 固定情報が動的生成やセーブデータから上書きされないことを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const SCENARIO_LOADER := preload("res://scripts/ScenarioLoader.gd")
const CONTEXT_SELECTOR := preload("res://scripts/ContextSelector.gd")
const DECISION_VALIDATOR := preload("res://scripts/TurnDecisionValidator.gd")
const DYNAMIC_VALIDATOR := preload("res://scripts/DynamicWorldValidator.gd")
const SCENARIO_PATH := "res://data/scenarios/gray_bell_village.json"

var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# ----------------------------------------------------------
	# データ単体、AI公開境界、正式反映、セーブ復元の順に検証します。
	# どこで壊れたかを特定しやすいよう、各検証は独立した関数に分けます。
	# ----------------------------------------------------------

	var load_result: Dictionary = SCENARIO_LOADER.load_scenario(SCENARIO_PATH)
	if not bool(load_result.get("ok", false)):
		findings.append("schema v3 scenario failed: %s" % str(load_result.get("errors", [])))
		_finish()
		return
	var scenario := load_result.get("data", {}) as Dictionary
	test_immutable_bible(scenario)
	test_dynamic_boundaries(scenario)
	var scene = await _spawn_scene()
	test_public_knowledge_boundary(scene)
	test_runtime_state_and_restore(scene)
	await _destroy_scene(scene)
	_finish()


# ==========================================================
# 固定台帳
# ==========================================================


func test_immutable_bible(scenario: Dictionary) -> void:
	if int(scenario.get("schema_version", 0)) != 3:
		findings.append("scenario schema version is not 3")
	var immutable_text := JSON.stringify((scenario.get("truth", {}) as Dictionary).get("immutable_facts", []))
	if not immutable_text.contains("ハル") or not immutable_text.contains("生存"):
		findings.append("Haru survival is not an immutable fact")
	for character_value in scenario.get("core_characters", []):
		var character := character_value as Dictionary
		for required_field in ["root_motives", "behavior_rules", "knowledge_ids", "secret_knowledge_ids", "initial_character_state"]:
			if not character.has(required_field):
				findings.append("core character %s lacks %s" % [character.get("id", ""), required_field])
	for knowledge_value in scenario.get("knowledge_entries", []):
		var knowledge := knowledge_value as Dictionary
		if bool(knowledge.get("core", false)) and bool(knowledge.get("dynamic_sources_allowed", false)):
			findings.append("core knowledge %s allows a dynamic source" % knowledge.get("id", ""))
	var generation_policy := scenario.get("generation_policy", {}) as Dictionary
	if bool((generation_policy.get("dynamic_events", {}) as Dictionary).get("enabled", true)):
		findings.append("dynamic side events are enabled")


# ==========================================================
# 動的生成境界
# ==========================================================


func test_dynamic_boundaries(scenario: Dictionary) -> void:
	var snapshot := {
		"turn_count": 3,
		"current_location_id": "village_square",
		"selected_character_id": "mina",
		"discovered_knowledge_ids": ["k_bell_public_effects"],
		"dynamic_world": {
			"characters": [],
			"locations": [],
			"items": [],
			"organizations": [],
			"facts": [],
			"rumors": []
		}
	}
	var valid_location := {
		"id": "dyn_square_storehouse",
		"name": "広場裏の物置",
		"description": "薪と空の樽が置かれた小さな物置。",
		"summary": "一時的に雨風を避けられる。",
		"connected_location_ids": ["village_square"],
		"visible_features": ["薪", "空の樽"],
		"atmosphere": "乾いた木の匂いがする。",
		"aliases": ["物置"],
		"tags": ["shelter"],
		"related_ids": ["village_square"]
	}
	var location_result: Dictionary = DYNAMIC_VALIDATOR.validate_updates(
		{"characters_add": [], "locations_add": [valid_location], "rumors_add": [], "facts_add": []},
		scenario,
		snapshot,
		"act",
		"emergent_action"
	)
	if not bool(location_result.get("ok", false)):
		findings.append("safe supplemental location was rejected")

	var forbidden_location := valid_location.duplicate(true)
	forbidden_location["id"] = "dyn_secret_storehouse"
	forbidden_location["description"] = "銀鈴草と封印儀式の答えが置かれている。"
	var forbidden_result: Dictionary = DYNAMIC_VALIDATOR.validate_updates(
		{"characters_add": [], "locations_add": [forbidden_location], "rumors_add": [], "facts_add": []},
		scenario,
		snapshot,
		"act",
		"emergent_action"
	)
	if bool(forbidden_result.get("ok", false)):
		findings.append("supplemental location can contain core information")

	var rumor_result: Dictionary = DYNAMIC_VALIDATOR.validate_updates(
		{
			"characters_add": [],
			"locations_add": [],
			"rumors_add": [{
				"id": "dyn_rumor_bell_effect",
				"knowledge_id": "k_bell_public_effects",
				"source_character_id": "mina",
				"summary": "AIが自由に作った偽の説明",
				"related_ids": ["mina"]
			}],
			"facts_add": []
		},
		scenario,
		snapshot,
		"talk",
		"emergent_action"
	)
	if not bool(rumor_result.get("ok", false)):
		findings.append("canonical rumor was rejected")
	else:
		var cleaned_rumor := ((rumor_result.get("updates", {}) as Dictionary).get("rumors_add", []) as Array)[0] as Dictionary
		if str(cleaned_rumor.get("summary", "")).contains("偽の説明"):
			findings.append("AI free-text rumor was persisted")


# ==========================================================
# AI公開境界と可変状態
# ==========================================================


func test_public_knowledge_boundary(scene) -> void:
	var context: Dictionary = CONTEXT_SELECTOR.build_public_decision_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"ハルは生きているの？ 鐘の被害も教えて"
	)
	var serialized := JSON.stringify(context)
	if serialized.contains("k_haru_alive_hidden") or serialized.contains("鐘楼から離れた森の岩陰"):
		findings.append("unrevealed Haru survival leaked to public context")
	if not serialized.contains("粉屋のヨルン"):
		findings.append("concrete public bell incident is unavailable to Mina")


func test_runtime_state_and_restore(scene) -> void:
	var context: Dictionary = CONTEXT_SELECTOR.build_public_decision_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"talk",
		"鐘で村人に何が起きたの？"
	)
	var decision := {
		"decision_type": "talk",
		"intent_id": "ask_bell_rumor",
		"outcome": "success",
		"target": {"kind": "character", "id": "mina", "label": "ミナ"},
		"effect_ids": ["intent:ask_bell_rumor"],
		"knowledge_ids": ["k_villager_bell_incident"],
		"character_state_updates": [{
			"character_id": "mina",
			"trust_delta": 1,
			"fear_delta": 0,
			"cooperation_delta": 1,
			"temporary_emotion": "慎重な安堵",
			"attitude_tag": "具体的に説明する",
			"reason": "被害を真剣に尋ねたため"
		}],
		"world_updates": DYNAMIC_VALIDATOR.empty_updates(),
		"ending_candidate_id": "",
		"evidence": ["鐘で村人に何が起きたの？"],
		"reason": "鐘の具体的被害を尋ねた。",
		"needs_clarification": false
	}
	var validation: Dictionary = DECISION_VALIDATOR.validate_decision(
		decision,
		context,
		"talk",
		"鐘で村人に何が起きたの？",
		scene.scenario_data,
		scene.session.to_state_snapshot()
	)
	if not bool(validation.get("ok", false)):
		findings.append("knowledge and relationship decision was rejected")
		return
	scene.apply_validated_turn_decision(
		validation.get("decision", {}),
		"鐘で村人に何が起きたの？",
		"talk",
		scene.session.begin_request()
	)
	if not scene.session.discovered_knowledge_ids.has("k_villager_bell_incident"):
		findings.append("discovered knowledge ID was not applied")
	if int((scene.session.character_states["mina"] as Dictionary).get("trust", 0)) != 1:
		findings.append("mutable character trust was not applied")

	var restored = scene.build_session_from_scenario(scene.scenario_data)
	restored.apply_save_snapshot(scene.session.to_save_snapshot())
	if not restored.discovered_knowledge_ids.has("k_villager_bell_incident"):
		findings.append("discovered knowledge ID was not restored")
	if int((restored.character_states["mina"] as Dictionary).get("cooperation", 0)) != 2:
		findings.append("mutable cooperation was not restored")
	var mina_row := _row_by_id(scene.scenario_data.get("core_characters", []), "mina")
	if (mina_row.get("root_motives", []) as Array).is_empty():
		findings.append("immutable character motives disappeared after restore")


# ==========================================================
# テスト共通処理
# ==========================================================


func _row_by_id(rows: Array, target_id: String) -> Dictionary:
	for row_value in rows:
		if row_value is Dictionary and str((row_value as Dictionary).get("id", "")) == target_id:
			return row_value as Dictionary
	return {}


func _spawn_scene():
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func _destroy_scene(scene: Node) -> void:
	if scene != null:
		scene.queue_free()
		await process_frame


func _finish() -> void:
	if findings.is_empty():
		print("SCENARIO_BIBLE_V3_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("SCENARIO_BIBLE_V3_FAIL: %s" % finding)
	quit(1)
