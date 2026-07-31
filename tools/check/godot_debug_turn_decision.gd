extends SceneTree


# ==========================================================
# TurnDecision新経路の回帰テスト
# AI通信を使わず、公開コンテキストから正式状態反映までを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const CONTEXT_SELECTOR := preload("res://scripts/ContextSelector.gd")
const DECISION_VALIDATOR := preload("res://scripts/TurnDecisionValidator.gd")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = await spawn_scene()
	test_public_context_hides_future_contract(scene)
	test_typed_decision_validation(scene)
	test_validated_implicit_world_move(scene)
	test_system_owned_effect_application(scene)
	test_scene_position(scene)
	test_ai_ending_judgment_is_required(scene)
	test_rejection_is_not_transcript(scene)
	test_semantic_memory_retrieval(scene)
	await destroy_scene(scene)

	if findings.is_empty():
		print("TURN_DECISION_ARCHITECTURE_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("TURN_DECISION_ARCHITECTURE_FAIL: %s" % finding)
	quit(1)


# ----------------------------------------------------------
# 開始時に未認知の場所、未成立フラグ、将来の行動・結末一覧を送りません。
# ----------------------------------------------------------
func test_public_context_hides_future_contract(scene) -> void:
	var context := build_context(scene, "talk", "こんにちは")
	var serialized := JSON.stringify(context)
	for forbidden in [
		"old_bell_tower_ruins",
		"learned_ritual",
		"ring_bell_three_times_with_herb",
		"monster_released"
	]:
		if serialized.contains(forbidden):
			findings.append("公開コンテキストへ未発見情報 `%s` が含まれています。" % forbidden)
	var move_ids: Array = []
	for move_value in context.get("available_moves", []):
		move_ids.append(str((move_value as Dictionary).get("id", "")))
	if not move_ids.has("inn") or not move_ids.has("forest_entrance"):
		findings.append("開始時の認知済み接続先が移動候補にありません。")
	if move_ids.has("frontier_outpost_gate"):
		findings.append("未認知の古い見張り台跡が移動候補へ含まれています。")
	if not scene.presentation_reveals_unavailable_secret("鐘は怪異を封じるための装置だ。"):
		findings.append("未発見の中心秘密を含む演出を出力時に検出できません。")


# ----------------------------------------------------------
# 入力原文にない根拠は型付きエラーになり、文言一致に依存しません。
# ----------------------------------------------------------
func test_typed_decision_validation(scene) -> void:
	var context := build_context(scene, "talk", "ハルの手紙をミナに見せる")
	var bad := build_decision(
		"talk",
		"ask_about_haru_letter",
		"",
		["intent:ask_about_haru_letter"],
		["存在しない引用"]
	)
	var result: Dictionary = DECISION_VALIDATOR.validate_decision(
		bad,
		context,
		"talk",
		"ハルの手紙をミナに見せる"
	)
	if bool(result.get("ok", false)):
		findings.append("入力文にない根拠を持つ判断が採用されました。")
	var codes: Array = []
	for error_value in result.get("errors", []):
		codes.append(str((error_value as Dictionary).get("code", "")))
	if not codes.has("EVIDENCE_NOT_IN_INPUT"):
		findings.append("根拠不一致が型付きエラーになっていません。")


# ----------------------------------------------------------
# 正式場所名を含まない入力でも、AIが公開候補から一意に選んだ後は移動できます。
# ----------------------------------------------------------
func test_validated_implicit_world_move(scene) -> void:
	var input := "暖かく人のいる場所へ移る"
	var context := build_context(scene, "move", input)
	var decision := build_decision(
		"world_move",
		"move_to_location",
		"",
		["intent:move_to_location"],
		["暖かく人のいる場所"]
	)
	decision["target"] = {"kind": "location", "id": "inn", "label": "宿屋"}
	var result: Dictionary = DECISION_VALIDATOR.validate_decision(decision, context, "move", input)
	if not bool(result.get("ok", false)):
		findings.append("公開候補から解決した曖昧移動が検証を通りません。")
		return
	scene.apply_validated_turn_decision(
		result.get("decision", {}),
		input,
		"move",
		scene.session.begin_request()
	)
	if scene.session.current_location_id != "inn":
		findings.append("検証済み曖昧移動が旧場所名文字列検査で拒否されました。")
	scene.move_player_to_location(scene.session.locations["village_square"])


# ----------------------------------------------------------
# AIはeffect_idだけを選び、正式フラグはシナリオ定義から反映されます。
# ----------------------------------------------------------
func test_system_owned_effect_application(scene) -> void:
	var context := build_context(scene, "talk", "ハルの手紙をミナに見せる")
	var decision := build_decision(
		"talk",
		"ask_about_haru_letter",
		"",
		["intent:ask_about_haru_letter"],
		["ハルの手紙"]
	)
	var result: Dictionary = DECISION_VALIDATOR.validate_decision(
		decision,
		context,
		"talk",
		"ハルの手紙をミナに見せる"
	)
	if not bool(result.get("ok", false)):
		findings.append("正しい会話判断が検証を通りません。")
		return
	scene.apply_validated_turn_decision(
		result.get("decision", {}),
		"ハルの手紙をミナに見せる",
		"talk",
		scene.session.begin_request()
	)
	if not scene.session.get_flag("bell_incident_known"):
		findings.append("effect_idからシナリオ定義のフラグ効果が適用されません。")
	if scene.session.memory_events.is_empty():
		findings.append("重要進行が構造化記憶へ保存されません。")


# ----------------------------------------------------------
# 場面内位置は正式locationを変更せず、独立した位置状態へ保存します。
# ----------------------------------------------------------
func test_scene_position(scene) -> void:
	scene.session.current_location_id = "village_square"
	var context := build_context(scene, "act", "近くの家に入って身を隠す")
	var decision := build_decision(
		"scene_move",
		"none",
		"",
		[],
		["近くの家"]
	)
	decision["target"] = {"kind": "scene_position", "id": "nearby_house", "label": "広場沿いの民家"}
	var result: Dictionary = DECISION_VALIDATOR.validate_decision(
		decision,
		context,
		"act",
		"近くの家に入って身を隠す"
	)
	if not bool(result.get("ok", false)):
		findings.append("公開された場面内位置への移動が検証を通りません。")
		return
	scene.apply_validated_turn_decision(
		result.get("decision", {}),
		"近くの家に入って身を隠す",
		"act",
		scene.session.begin_request()
	)
	if scene.session.current_location_id != "village_square":
		findings.append("場面内移動が正式locationを変更しました。")
	if str(scene.session.scene_position.get("id", "")) != "nearby_house":
		findings.append("場面内位置がセッションへ保存されません。")


# ----------------------------------------------------------
# 構造条件だけ満たしても、ai_judgment_requiredの候補がなければ拒否します。
# ----------------------------------------------------------
func test_ai_ending_judgment_is_required(scene) -> void:
	scene.session.current_location_id = "old_bell_tower_ruins"
	for state_id in ["bell_incident_known", "learned_ritual", "obtained_silver_bell_herb", "entered_bell_tower"]:
		scene.session.set_flag(state_id, true)
	if not scene.session.inventory.has("銀鈴草"):
		scene.session.inventory.append("銀鈴草")
	var input := "銀鈴草を供えて鐘を三度鳴らし、封印を修復する"
	var context := build_context(scene, "act", input)
	var decision := build_decision(
		"action",
		"ring_bell_three_times_with_herb",
		"",
		["intent:ring_bell_three_times_with_herb"],
		["銀鈴草を供えて", "鐘を三度鳴らし", "封印を修復する"]
	)
	var result: Dictionary = DECISION_VALIDATOR.validate_decision(decision, context, "act", input)
	var found_required_error := false
	for error_value in result.get("errors", []):
		if str((error_value as Dictionary).get("code", "")) == "MISSING_AI_ENDING_JUDGMENT":
			found_required_error = true
	if not found_required_error:
		findings.append("AI必須エンディングが候補なしでも採用可能です。")


# ----------------------------------------------------------
# 却下通知はUI専用配列へ入り、次ターンのAIが読む物語ログを汚しません。
# ----------------------------------------------------------
func test_rejection_is_not_transcript(scene) -> void:
	var start_size: int = scene.session.transcript.size()
	scene.handle_turn_decision_failure(
		{},
		"失敗入力",
		"act",
		scene.session.begin_request(),
		[{"code": "INTENT_NOT_AVAILABLE", "repairable": false, "message": "test", "details": {}}]
	)
	if scene.session.transcript.size() != start_size:
		findings.append("却下通知が物語transcriptへ混入しました。")
	if scene.session.ui_notifications.is_empty():
		findings.append("却下通知がUI通知履歴へ保存されません。")


# ----------------------------------------------------------
# 表記が違っても同じ概念の古い記憶を取得できることを確認します。
# ----------------------------------------------------------
func test_semantic_memory_retrieval(scene) -> void:
	scene.session.memory_events = [{
		"id": "memory_old",
		"summary": "銀鈴草を祭壇へ捧げた。",
		"location_id": "old_bell_tower_ruins",
		"action_intent_id": "ring_bell_three_times_with_herb",
		"entity_ids": ["silver_bell_herb"],
		"semantic_tags": ["offering"],
		"turn": 1
	}]
	for index in range(9):
		scene.session.memory_events.append({
			"id": "memory_recent_%s" % index,
			"summary": "村で天気について短く話した。",
			"location_id": "village_square",
			"action_intent_id": "none",
			"entity_ids": [],
			"semantic_tags": ["smalltalk"],
			"turn": index + 2
		})
	var context := build_context(scene, "consult", "以前、薬草を供えたことを確認したい")
	var found_old := false
	for memory_value in context.get("relevant_memory", []):
		if memory_value is Dictionary and str((memory_value as Dictionary).get("id", "")) == "memory_old":
			found_old = true
	if not found_old:
		findings.append("意味が同じ別表現から古い構造化記憶を取得できません。")


func build_context(scene, action_mode: String, input: String) -> Dictionary:
	return CONTEXT_SELECTOR.build_public_decision_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		action_mode,
		input
	)


func build_decision(
	decision_type: String,
	intent_id: String,
	ending_id: String,
	effect_ids: Array,
	evidence: Array
) -> Dictionary:
	return {
		"decision_type": decision_type,
		"intent_id": intent_id,
		"outcome": "success",
		"target": {"kind": "none", "id": "", "label": ""},
		"effect_ids": effect_ids,
		"ending_candidate_id": ending_id,
		"evidence": evidence,
		"reason": "回帰テスト",
		"needs_clarification": false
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
