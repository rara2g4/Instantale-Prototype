extends RefCounted
class_name TurnDecisionValidator

const DynamicWorldValidatorScript = preload("res://scripts/DynamicWorldValidator.gd")

# ==========================================================
# AI進行判断の検証器
# AIには「何が起きたか」だけを選ばせ、正式なフラグ値や所持品の内容は
# シナリオ定義からシステムが適用します。
# ==========================================================


const ROOT_FIELDS := [
	"decision_type",
	"intent_id",
	"outcome",
	"target",
	"effect_ids",
	"knowledge_ids",
	"character_state_updates",
	"world_updates",
	"ending_candidate_id",
	"evidence",
	"reason",
	"needs_clarification"
]
const DECISION_TYPES := ["talk", "action", "world_move", "scene_move", "consult", "clarification"]
const OUTCOMES := ["success", "partial_success", "failure"]
const MODE_DECISION_TYPES := {
	"talk": ["talk", "clarification"],
	"act": ["action", "scene_move", "clarification"],
	"move": ["world_move", "scene_move", "clarification"],
	"consult": ["consult", "clarification"]
}


static func validate_decision(
	payload: Dictionary,
	context_packet: Dictionary,
	action_mode: String,
	user_text: String,
	scenario: Dictionary = {},
	session_snapshot: Dictionary = {}
) -> Dictionary:
	# ----------------------------------------------------------
	# 形式、今回公開された候補、入力文中の根拠を順番に確認します。
	# エラーは文章ではなくcodeとrepairableを持つため、表示文を変更しても
	# AIへの修正再問い合わせ判定が壊れません。
	# ----------------------------------------------------------

	var errors: Array = []
	var cleaned := _empty_decision()
	for key_value in payload.keys():
		var key := str(key_value)
		if key != "_raw_text" and not ROOT_FIELDS.has(key):
			errors.append(_error("UNKNOWN_FIELD", true, "進行判断に未知の項目があります。", {"field": key}))

	var decision_type := str(payload.get("decision_type", "")).strip_edges()
	var intent_id := str(payload.get("intent_id", "none")).strip_edges()
	var outcome := str(payload.get("outcome", "")).strip_edges()
	var reason := str(payload.get("reason", "")).strip_edges()
	var ending_candidate_id := str(payload.get("ending_candidate_id", "")).strip_edges()
	var clarification_value: Variant = payload.get("needs_clarification", false)
	var needs_clarification: bool = false
	if clarification_value is bool:
		needs_clarification = clarification_value
	if not (clarification_value is bool):
		errors.append(_error("INVALID_CLARIFICATION_FLAG", true, "確認要否は真偽値で指定してください。"))

	if not DECISION_TYPES.has(decision_type):
		errors.append(_error("INVALID_DECISION_TYPE", true, "進行判断の種類が不正です。"))
	if not OUTCOMES.has(outcome):
		errors.append(_error("INVALID_OUTCOME", true, "行動結果の種類が不正です。"))
	var allowed_types: Array = MODE_DECISION_TYPES.get(action_mode, [])
	if not decision_type.is_empty() and not allowed_types.has(decision_type):
		errors.append(_error(
			"MODE_MISMATCH",
			true,
			"選択中の入力モードと進行判断が一致しません。",
			{"mode": action_mode, "decision_type": decision_type}
		))

	var available_intents := _rows_by_id(context_packet.get("available_action_intents", []))
	if intent_id != "none" and not available_intents.has(intent_id):
		errors.append(_error(
			"INTENT_NOT_AVAILABLE",
			false,
			"その行動は現在の場所や状況では成立しません。",
			{"intent_id": intent_id}
		))

	var selected_intent := available_intents.get(intent_id, {}) as Dictionary
	var target_result := _validate_target(
		payload.get("target", {}),
		context_packet,
		decision_type,
		selected_intent
	)
	errors.append_array(target_result.get("errors", []))
	var target := target_result.get("target", {}) as Dictionary

	var evidence_result := _validate_evidence(payload.get("evidence", []), user_text, intent_id, decision_type)
	errors.append_array(evidence_result.get("errors", []))
	var evidence: Array = evidence_result.get("evidence", [])

	var effect_result := _validate_effects(
		payload.get("effect_ids", []),
		selected_intent,
		intent_id,
		outcome,
		needs_clarification
	)
	errors.append_array(effect_result.get("errors", []))
	var effect_ids: Array = effect_result.get("effect_ids", [])

	var knowledge_result := _validate_knowledge_ids(
		payload.get("knowledge_ids", []),
		context_packet,
		intent_id,
		outcome,
		needs_clarification
	)
	errors.append_array(knowledge_result.get("errors", []))
	var knowledge_ids: Array = knowledge_result.get("knowledge_ids", [])

	var character_update_result := _validate_character_state_updates(
		payload.get("character_state_updates", []),
		context_packet,
		decision_type,
		outcome,
		needs_clarification
	)
	errors.append_array(character_update_result.get("errors", []))
	var character_state_updates: Array = character_update_result.get("updates", [])

	var world_updates := DynamicWorldValidatorScript.empty_updates()
	var world_value: Variant = payload.get("world_updates", DynamicWorldValidatorScript.empty_updates())
	if scenario.is_empty() or session_snapshot.is_empty():
		if _world_updates_have_rows(world_value):
			errors.append(_error("WORLD_CONTEXT_MISSING", false, "動的世界の検証資料がありません。"))
	else:
		var world_result: Dictionary = DynamicWorldValidatorScript.validate_updates(
			world_value,
			scenario,
			session_snapshot,
			action_mode,
			intent_id
		)
		world_updates = world_result.get("updates", DynamicWorldValidatorScript.empty_updates())
		for world_error_value in world_result.get("errors", []):
			errors.append(_error("INVALID_WORLD_UPDATE", false, str(world_error_value)))

	var ending_result := _validate_ending(
		ending_candidate_id,
		intent_id,
		outcome,
		context_packet.get("eligible_endings", [])
	)
	errors.append_array(ending_result.get("errors", []))

	if needs_clarification:
		decision_type = "clarification"
		intent_id = "none"
		outcome = "failure"
		effect_ids = []
		knowledge_ids = []
		character_state_updates = []
		world_updates = DynamicWorldValidatorScript.empty_updates()
		ending_candidate_id = ""

	cleaned = {
		"decision_type": decision_type,
		"intent_id": intent_id,
		"outcome": outcome,
		"target": target,
		"effect_ids": effect_ids,
		"knowledge_ids": knowledge_ids,
		"character_state_updates": character_state_updates,
		"world_updates": world_updates,
		"ending_candidate_id": ending_candidate_id,
		"evidence": evidence,
		"reason": reason.left(800),
		"needs_clarification": needs_clarification
	}
	return {"ok": errors.is_empty(), "decision": cleaned, "errors": errors}


static func _validate_knowledge_ids(
	value: Variant,
	context_packet: Dictionary,
	intent_id: String,
	outcome: String,
	needs_clarification: bool
) -> Dictionary:
	var errors: Array = []
	var result: Array = []
	if not (value is Array):
		return {
			"knowledge_ids": result,
			"errors": [_error("INVALID_KNOWLEDGE_IDS", true, "知識IDは配列で指定してください。")]
		}
	var allowed := _rows_by_id(context_packet.get("available_knowledge", []))
	for id_value in (value as Array).slice(0, 4):
		if not (id_value is String):
			errors.append(_error("INVALID_KNOWLEDGE_ID", true, "知識IDは文字列で指定してください。"))
			continue
		var knowledge_id := str(id_value).strip_edges()
		if not allowed.has(knowledge_id):
			errors.append(_error(
				"KNOWLEDGE_NOT_AVAILABLE",
				false,
				"その情報は今回の応答では開示できません。",
				{"knowledge_id": knowledge_id}
			))
		else:
			var knowledge := allowed[knowledge_id] as Dictionary
			var allowed_intent_ids: Array = knowledge.get("allowed_intent_ids", [])
			if not bool(knowledge.get("is_discovered", false)) \
					and not allowed_intent_ids.is_empty() \
					and not allowed_intent_ids.has(intent_id):
				errors.append(_error(
					"KNOWLEDGE_INTENT_MISMATCH",
					false,
					"その情報は今回の行動意図では新しく開示できません。",
					{"knowledge_id": knowledge_id, "intent_id": intent_id}
				))
			elif not result.has(knowledge_id):
				result.append(knowledge_id)
	if (needs_clarification or outcome == "failure") and not result.is_empty():
		errors.append(_error("KNOWLEDGE_ON_FAILED_ACTION", true, "不成立の行動で新しい情報を開示できません。"))
	return {"knowledge_ids": result, "errors": errors}


static func _validate_character_state_updates(
	value: Variant,
	context_packet: Dictionary,
	decision_type: String,
	outcome: String,
	needs_clarification: bool
) -> Dictionary:
	var errors: Array = []
	var result: Array = []
	if not (value is Array):
		return {
			"updates": result,
			"errors": [_error("INVALID_CHARACTER_STATE_UPDATES", true, "人物状態更新は配列で指定してください。")]
		}
	if (value as Array).size() > 1:
		errors.append(_error("TOO_MANY_CHARACTER_STATE_UPDATES", true, "1ターンに更新できる人物状態は1人分までです。"))
	var selected_character := context_packet.get("selected_character", {}) as Dictionary
	var selected_id := str(selected_character.get("id", ""))
	for row_value in (value as Array).slice(0, 1):
		if not (row_value is Dictionary):
			errors.append(_error("INVALID_CHARACTER_STATE_UPDATE", true, "人物状態更新はオブジェクトで指定してください。"))
			continue
		var row := row_value as Dictionary
		for key_value in row.keys():
			if str(key_value) not in ["character_id", "trust_delta", "fear_delta", "cooperation_delta", "temporary_emotion", "attitude_tag", "reason"]:
				errors.append(_error("UNKNOWN_CHARACTER_STATE_FIELD", true, "人物状態更新に未知の項目があります。"))
		var character_id := str(row.get("character_id", "")).strip_edges()
		if character_id.is_empty() or character_id != selected_id:
			errors.append(_error("CHARACTER_STATE_TARGET_MISMATCH", false, "現在の会話相手以外の人物状態は更新できません。"))
			continue
		if decision_type not in ["talk", "action"] or outcome == "failure" or needs_clarification:
			errors.append(_error("CHARACTER_STATE_ON_FAILED_ACTION", true, "不成立または非対人の判断では人物状態を更新できません。"))
			continue
		var trust_delta := int(row.get("trust_delta", 0))
		var fear_delta := int(row.get("fear_delta", 0))
		var cooperation_delta := int(row.get("cooperation_delta", 0))
		if absi(trust_delta) > 1 or absi(fear_delta) > 1 or absi(cooperation_delta) > 1:
			errors.append(_error("CHARACTER_STATE_DELTA_OUT_OF_RANGE", true, "人物状態は1ターンに各1段階までしか変化できません。"))
			continue
		result.append({
			"character_id": character_id,
			"trust_delta": trust_delta,
			"fear_delta": fear_delta,
			"cooperation_delta": cooperation_delta,
			"temporary_emotion": str(row.get("temporary_emotion", "")).strip_edges().left(80),
			"attitude_tag": str(row.get("attitude_tag", "")).strip_edges().left(40),
			"reason": str(row.get("reason", "")).strip_edges().left(400)
		})
	return {"updates": result, "errors": errors}


static func _world_updates_have_rows(value: Variant) -> bool:
	if not (value is Dictionary):
		return true
	var updates := value as Dictionary
	for key in ["characters_add", "locations_add", "rumors_add"]:
		if updates.get(key, []) is Array and not (updates.get(key, []) as Array).is_empty():
			return true
	return false


static func errors_are_repairable(errors: Array) -> bool:
	# ----------------------------------------------------------
	# 日本語メッセージの部分一致ではなく、型付きエラーの属性だけを見ます。
	# プレイヤー側の条件不足は再問い合わせしても解決しないためfalseです。
	# ----------------------------------------------------------

	if errors.is_empty():
		return false
	for error_value in errors:
		if not (error_value is Dictionary) or not bool((error_value as Dictionary).get("repairable", false)):
			return false
	return true


static func _validate_target(
	target_value: Variant,
	context_packet: Dictionary,
	decision_type: String,
	intent: Dictionary
) -> Dictionary:
	var errors: Array = []
	var target := {"kind": "", "id": "", "label": ""}
	if not (target_value is Dictionary):
		return {
			"target": target,
			"errors": [_error("INVALID_TARGET", true, "対象情報はオブジェクトで指定してください。")]
		}
	var source := target_value as Dictionary
	for key_value in source.keys():
		if str(key_value) not in ["kind", "id", "label"]:
			errors.append(_error("UNKNOWN_TARGET_FIELD", true, "対象情報に未知の項目があります。"))
	target = {
		"kind": str(source.get("kind", "")).strip_edges(),
		"id": str(source.get("id", "")).strip_edges(),
		"label": str(source.get("label", "")).strip_edges().left(120)
	}

	if decision_type == "world_move":
		var move_ids := _collect_ids(context_packet.get("available_moves", []))
		if str(target.id).is_empty() or not move_ids.has(str(target.id)):
			errors.append(_error(
				"MOVE_TARGET_NOT_AVAILABLE",
				false,
				"その移動先は現在地から選べません。",
				{"target_id": target.id}
			))
		target.kind = "location"
	elif decision_type == "scene_move":
		var scene_ids := _collect_ids(context_packet.get("scene_affordances", []))
		if str(target.id).is_empty() or not scene_ids.has(str(target.id)):
			errors.append(_error(
				"SCENE_TARGET_NOT_AVAILABLE",
				false,
				"その場面内の移動先は、現在の場所では利用できません。",
				{"target_id": target.id}
			))
		target.kind = "scene_position"
	elif decision_type == "talk":
		var selected_character := context_packet.get("selected_character", {}) as Dictionary
		var selected_id := str(selected_character.get("id", ""))
		if not str(target.id).is_empty() and str(target.id) != selected_id:
			errors.append(_error(
				"TALK_TARGET_MISMATCH",
				false,
				"会話対象が現在選択中の人物と一致しません。",
				{"target_id": target.id}
			))
		target.kind = "character" if not selected_id.is_empty() else "none"
	elif decision_type == "action" and not str(target.id).is_empty():
		var allowed_target_ids: Array = intent.get("target_object_ids", [])
		if not allowed_target_ids.has(str(target.id)):
			errors.append(_error(
				"ACTION_TARGET_NOT_AVAILABLE",
				false,
				"その対象は今回の行動候補に含まれていません。",
				{"target_id": target.id}
			))
	return {"target": target, "errors": errors}


static func _validate_evidence(
	evidence_value: Variant,
	user_text: String,
	intent_id: String,
	decision_type: String
) -> Dictionary:
	var errors: Array = []
	var evidence: Array = []
	if not (evidence_value is Array):
		return {
			"evidence": evidence,
			"errors": [_error("INVALID_EVIDENCE", true, "判断根拠は配列で指定してください。")]
		}
	for evidence_entry in (evidence_value as Array).slice(0, 4):
		if not (evidence_entry is String):
			errors.append(_error("INVALID_EVIDENCE", true, "判断根拠には入力文の一部だけを指定してください。"))
			continue
		var snippet := str(evidence_entry).strip_edges()
		if snippet.is_empty():
			continue
		if not user_text.contains(snippet):
			errors.append(_error(
				"EVIDENCE_NOT_IN_INPUT",
				true,
				"判断根拠がプレイヤー入力の引用になっていません。",
				{"evidence": snippet}
			))
		elif not evidence.has(snippet):
			evidence.append(snippet)
	var requires_evidence := intent_id != "none" or decision_type in ["world_move", "scene_move"]
	if requires_evidence and decision_type != "clarification" and evidence.is_empty():
		errors.append(_error("MISSING_EVIDENCE", true, "進行を成立させるには入力文中の根拠が必要です。"))
	return {"evidence": evidence, "errors": errors}


static func _validate_effects(
	effect_value: Variant,
	intent: Dictionary,
	intent_id: String,
	outcome: String,
	needs_clarification: bool
) -> Dictionary:
	var errors: Array = []
	var effect_ids: Array = []
	if not (effect_value is Array):
		return {
			"effect_ids": effect_ids,
			"errors": [_error("INVALID_EFFECT_IDS", true, "効果IDは配列で指定してください。")]
		}
	for effect_id_value in effect_value:
		if effect_id_value is String:
			var effect_id := str(effect_id_value).strip_edges()
			if not effect_id.is_empty() and not effect_ids.has(effect_id):
				effect_ids.append(effect_id)
		else:
			errors.append(_error("INVALID_EFFECT_ID", true, "効果IDは文字列で指定してください。"))

	var allowed_effect_ids: Array = intent.get("effect_ids", [])
	for effect_id in effect_ids:
		if not allowed_effect_ids.has(effect_id):
			errors.append(_error(
				"EFFECT_NOT_ALLOWED",
				false,
				"今回の行動ではその正式効果を適用できません。",
				{"effect_id": effect_id}
			))

	if needs_clarification or outcome == "failure" or intent_id == "none":
		if not effect_ids.is_empty():
			errors.append(_error("EFFECT_ON_FAILED_ACTION", true, "不成立の行動には正式効果を付けられません。"))
	elif outcome == "success" and not allowed_effect_ids.is_empty():
		for allowed_id in allowed_effect_ids:
			if not effect_ids.has(allowed_id):
				errors.append(_error(
					"MISSING_REQUIRED_EFFECT",
					true,
					"成功判断に必要な正式効果が不足しています。",
					{"effect_id": allowed_id}
				))
	return {"effect_ids": effect_ids, "errors": errors}


static func _validate_ending(
	candidate_id: String,
	intent_id: String,
	outcome: String,
	endings_value: Variant
) -> Dictionary:
	var errors: Array = []
	var endings := _rows_by_id(endings_value)
	var matching_required_id := ""
	for ending_id_value in endings.keys():
		var ending := endings[ending_id_value] as Dictionary
		var required_intents: Array = (ending.get("hard_requirements", {}) as Dictionary).get("required_action_intent_ids", [])
		if required_intents.has(intent_id) and bool(ending.get("ai_judgment_required", false)):
			matching_required_id = str(ending_id_value)
			break

	if not candidate_id.is_empty() and not endings.has(candidate_id):
		errors.append(_error(
			"ENDING_NOT_ELIGIBLE",
			false,
			"その結末候補は現在の正式条件を満たしていません。",
			{"ending_id": candidate_id}
		))
	elif not candidate_id.is_empty():
		var ending := endings[candidate_id] as Dictionary
		var required_intents: Array = (ending.get("hard_requirements", {}) as Dictionary).get("required_action_intent_ids", [])
		if not required_intents.has(intent_id) or outcome != "success":
			errors.append(_error("ENDING_INTENT_MISMATCH", false, "行動判断と結末候補が一致しません。"))

	if not matching_required_id.is_empty() and outcome == "success" and candidate_id != matching_required_id:
		errors.append(_error(
			"MISSING_AI_ENDING_JUDGMENT",
			true,
			"この行動ではAIによる結末候補の判断が必要です。",
			{"expected_ending_id": matching_required_id}
		))
	return {"errors": errors}


static func _rows_by_id(rows_value: Variant) -> Dictionary:
	var result := {}
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if row_value is Dictionary:
			var row := row_value as Dictionary
			var id := str(row.get("id", "")).strip_edges()
			if not id.is_empty():
				result[id] = row
	return result


static func _collect_ids(rows_value: Variant) -> Array:
	var result: Array = []
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if row_value is Dictionary:
			var id := str((row_value as Dictionary).get("id", "")).strip_edges()
			if not id.is_empty():
				result.append(id)
	return result


static func _error(code: String, repairable: bool, message: String, details: Dictionary = {}) -> Dictionary:
	return {
		"code": code,
		"repairable": repairable,
		"message": message,
		"details": details.duplicate(true)
	}


static func _empty_decision() -> Dictionary:
	return {
		"decision_type": "",
		"intent_id": "none",
		"outcome": "failure",
		"target": {"kind": "", "id": "", "label": ""},
		"effect_ids": [],
		"knowledge_ids": [],
		"character_state_updates": [],
		"world_updates": DynamicWorldValidatorScript.empty_updates(),
		"ending_candidate_id": "",
		"evidence": [],
		"reason": "",
		"needs_clarification": false
	}
