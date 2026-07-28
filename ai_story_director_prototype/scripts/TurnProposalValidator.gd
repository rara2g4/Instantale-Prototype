extends RefCounted
class_name TurnProposalValidator


const DynamicWorldValidatorScript = preload("res://scripts/DynamicWorldValidator.gd")


# ==========================================================
# AIターン提案の検証境界
# AIが返したJSONは、台詞を含めてこのクラスを通過するまで正式結果ではありません。
# 1件でも進行上の不正があればターン全体を却下し、部分適用を防ぎます。
# ==========================================================


const ROOT_KEYS := [
	"context_request",
	"assistant_reply",
	"narration",
	"state_updates",
	"world_updates",
	"action_interpretation",
	"ending_judgment",
	"_raw_text"
]
const MAX_PAYLOAD_CHARS := 64000
const MAX_REPLY_CHARS := 2400
const MAX_NARRATION_CHARS := 3200
const MAX_SUMMARY_CHARS := 400
const MAX_REASON_CHARS := 500
const MAX_MEMORY_ROWS := 4
const MAX_MEMORY_CHARS := 300
const MAX_FLAG_UPDATES := 8
const MAX_INVENTORY_UPDATES := 6


static func validate_payload(
	payload: Dictionary,
	scenario: Dictionary,
	session_snapshot: Dictionary,
	action_mode: String,
	user_text: String
) -> Dictionary:
	# ----------------------------------------------------------
	# 検証は「形式 -> 行動意図 -> 状態/所持品 -> 移動」の順で行います。
	# 後段の許可範囲は行動意図に依存するため、この順序を変えないでください。
	# ----------------------------------------------------------

	action_mode = _normalize_action_mode(action_mode)
	var errors: Array = []
	var warnings: Array = []
	if JSON.stringify(payload).length() > MAX_PAYLOAD_CHARS:
		errors.append("AI応答が上限の%s文字を超えています。" % MAX_PAYLOAD_CHARS)

	for key_value in payload.keys():
		var key := str(key_value)
		if not ROOT_KEYS.has(key):
			errors.append("出力仕様にないルート項目 `%s` があります。" % key)
	_validate_payload_shape(payload, errors)

	var cleaned := _empty_payload()
	cleaned["context_request"] = {"required_ids": [], "reason": ""}
	cleaned["assistant_reply"] = _sanitize_reply(
		payload.get("assistant_reply", {}),
		scenario,
		session_snapshot,
		action_mode,
		errors
	)
	cleaned["narration"] = _bounded_string(payload.get("narration", ""), MAX_NARRATION_CHARS)
	_normalize_presentation_for_mode(cleaned, action_mode, warnings)

	# AI相談は読み取り専用です。AIが更新案を混ぜても、相談本文だけを採用します。
	if action_mode == "consult":
		if _payload_contains_mutation(payload):
			warnings.append("AI相談に含まれた状態変更・移動・エンディング候補を破棄しました。")
		cleaned["action_interpretation"] = {"intent_id": "none", "confidence": 0.0, "reason": "consult is read-only"}
		for secret_error in _secret_reveal_errors(cleaned, payload, scenario, session_snapshot):
			errors.append(secret_error)
		return _result(errors.is_empty(), cleaned, errors, warnings)

	var action_result := _validate_action_intent(
		payload.get("action_interpretation", {}),
		scenario,
		session_snapshot,
		action_mode,
		user_text
	)
	for error in action_result.get("errors", []):
		errors.append(error)
	for warning in action_result.get("warnings", []):
		warnings.append(warning)
	var intent_id := str(action_result.get("intent_id", "none"))
	var intent_row := action_result.get("intent", {}) as Dictionary
	var action_source := payload.get("action_interpretation", {}) as Dictionary if payload.get("action_interpretation", {}) is Dictionary else {}
	cleaned["action_interpretation"] = {
		"intent_id": intent_id,
		# confidenceはAIの自己申告値なので、正式判定には使用しません。
		"confidence": 1.0 if intent_id != "none" else 0.0,
		"reason": _bounded_string(action_source.get("reason", ""), MAX_REASON_CHARS),
		"execution_state": str(action_source.get("execution_state", "attempted" if intent_id != "none" else "question")),
		"target_ids": (action_source.get("target_ids", []) as Array).duplicate() if action_source.get("target_ids", []) is Array else [],
		"parameters": (action_source.get("parameters", {}) as Dictionary).duplicate(true) if action_source.get("parameters", {}) is Dictionary else {}
	}

	var update_result := _validate_state_updates(
		payload.get("state_updates", {}),
		scenario,
		session_snapshot,
		intent_row,
		action_mode,
		user_text
	)
	for error in update_result.get("errors", []):
		errors.append(error)
	for warning in update_result.get("warnings", []):
		warnings.append(warning)
	cleaned["state_updates"] = update_result.get("updates", {})

	# 移動はシステムが専用意図と移動先だけを確定します。AIが混ぜた長期記憶、
	# 動的世界、エンディング候補は移動成功そのものを不安定にしないよう破棄します。
	if action_mode == "move":
		if _payload_contains_non_movement_mutation(payload):
			warnings.append("移動提案に含まれた不要な状態変更・長期記憶・動的世界更新を破棄しました。")
		cleaned["world_updates"] = DynamicWorldValidatorScript.empty_updates()
		cleaned["ending_judgment"] = {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
		for secret_error in _secret_reveal_errors(cleaned, payload, scenario, session_snapshot):
			errors.append(secret_error)
		return _result(errors.is_empty(), cleaned, errors, warnings)

	var world_result: Dictionary = DynamicWorldValidatorScript.validate_updates(
		payload.get("world_updates", {}),
		scenario,
		session_snapshot,
		action_mode,
		intent_id
	)
	for error in world_result.get("errors", []):
		errors.append(error)
	cleaned["world_updates"] = world_result.get("updates", DynamicWorldValidatorScript.empty_updates())
	for secret_error in _secret_reveal_errors(cleaned, payload, scenario, session_snapshot):
		errors.append(secret_error)

	var ending_value: Variant = payload.get("ending_judgment", {})
	if ending_value is Dictionary:
		var candidate_id := str((ending_value as Dictionary).get("candidate_id", "")).strip_edges()
		var ending_rows := _rows_by_id(scenario.get("endings", []))
		if not candidate_id.is_empty() and not ending_rows.has(candidate_id):
			warnings.append("未知のエンディング候補 `%s` を破棄しました。" % candidate_id)
			candidate_id = ""
		elif not candidate_id.is_empty() and str((ending_rows[candidate_id] as Dictionary).get("trigger_mode", "action")) == "system_only":
			errors.append("system_onlyエンディング `%s` はAIから提案できません。" % candidate_id)
		elif not candidate_id.is_empty() and intent_id in ["", "none"]:
			errors.append("エンディング候補 `%s` には検証済み行動意図が必要です。" % candidate_id)
		cleaned["ending_judgment"] = {
			"candidate_id": candidate_id,
			"confidence": 0.0,
			"reason": _bounded_string((ending_value as Dictionary).get("reason", ""), MAX_REASON_CHARS),
			# エピローグは表示に使わず、正式文はシナリオ定義から生成します。
			"epilogue": ""
		}
	else:
		errors.append("ending_judgment はDictionaryである必要があります。")

	return _result(errors.is_empty(), cleaned, errors, warnings)


static func _validate_action_intent(
	action_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String,
	user_text: String
) -> Dictionary:
	# ----------------------------------------------------------
	# 自然文の意味分類自体はAIに任せます。
	# システムは、その分類が現在地・モード・前提条件・入力語と矛盾しないかだけを確認します。
	# ----------------------------------------------------------

	var errors: Array = []
	var warnings: Array = []
	if not (action_value is Dictionary):
		return {"intent_id": "none", "intent": {}, "errors": ["action_interpretation はDictionaryである必要があります。"], "warnings": warnings}

	action_mode = _normalize_action_mode(action_mode)
	var action := action_value as Dictionary
	var intents := _rows_by_id(scenario.get("action_intents", []))

	# 移動ボタンは入力分類そのものを表します。AIがnoneやemergent_actionを返しても、
	# システム側で専用意図へ固定し、移動成否をAI出力の揺らぎから切り離します。
	if action_mode == "move":
		if not intents.has("move_to_location"):
			return {"intent_id": "none", "intent": {}, "errors": ["移動専用の行動意図 `move_to_location` がありません。"], "warnings": warnings}
		var proposed_id := str(action.get("intent_id", "none"))
		if proposed_id != "move_to_location":
			warnings.append("移動モードの行動意図を `move_to_location` に正規化しました。")
		return {"intent_id": "move_to_location", "intent": intents["move_to_location"], "errors": errors, "warnings": warnings}

	var intent_id := str(action.get("intent_id", "none")).strip_edges()
	if intent_id.is_empty():
		intent_id = "none"
	if not intents.has(intent_id):
		return {"intent_id": "none", "intent": {}, "errors": ["未知の行動意図 `%s` です。" % intent_id], "warnings": warnings}

	var intent := intents[intent_id] as Dictionary
	if intent_id != "none":
		var execution_state := str(action.get("execution_state", "attempted"))
		if execution_state not in ["attempted", "declined", "hypothetical", "question"]:
			errors.append("action_interpretation.execution_state `%s` は不正です。" % execution_state)
		elif execution_state != "attempted":
			errors.append("行動意図 `%s` は実行状態ではありません。" % intent_id)
		var rejection_reason := _intent_rejection_reason(intent, scenario, snapshot, action_mode, user_text)
		if not rejection_reason.is_empty():
			errors.append("行動意図 `%s` は成立しません。%s" % [intent_id, rejection_reason])

	# AIが複数の結末行動を含む文を低優先度側へ誤分類した場合だけ、
	# シナリオに明示した競合判定語を使って高優先度の専用意図へ補正します。
	var highest := intent
	for candidate_value in scenario.get("action_intents", []):
		if typeof(candidate_value) != TYPE_DICTIONARY:
			continue
		var candidate := candidate_value as Dictionary
		if candidate.get("conflict_keyword_groups", []) is Array \
			and not (candidate.get("conflict_keyword_groups", []) as Array).is_empty() \
			and _input_matches_groups(user_text.to_lower(), candidate.get("conflict_keyword_groups", [])) \
			and _intent_rejection_reason(candidate, scenario, snapshot, action_mode, user_text).is_empty() \
			and int(candidate.get("priority", 0)) > int(highest.get("priority", 0)):
			highest = candidate
	if intent_id != "none" and str(highest.get("id", intent_id)) != intent_id:
		warnings.append("複数の結末行動が競合したため、優先度の高い `%s` を採用しました。" % str(highest.get("id", "")))
		intent = highest
		intent_id = str(highest.get("id", ""))

	return {"intent_id": intent_id, "intent": intent, "errors": errors, "warnings": warnings}


static func _intent_rejection_reason(
	intent: Dictionary,
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String,
	user_text: String
) -> String:
	action_mode = _normalize_action_mode(action_mode)
	var allowed_modes: Array = intent.get("allowed_modes", [])
	if not allowed_modes.is_empty() and not allowed_modes.has(action_mode):
		return "入力モード `%s` では実行できません。" % action_mode

	var current_location_id := str(snapshot.get("current_location_id", ""))
	var required_locations: Array = intent.get("required_location_ids", [])
	if not required_locations.is_empty() and not required_locations.has(current_location_id):
		return "現在地 `%s` は許可場所ではありません。" % current_location_id

	var selected_character_id := str(snapshot.get("selected_character_id", ""))
	var required_characters: Array = intent.get("required_character_ids", [])
	if not required_characters.is_empty() and not required_characters.has(selected_character_id):
		return "会話相手 `%s` からは成立しません。" % selected_character_id

	var state_values := snapshot.get("flags", {}) as Dictionary
	for state_id_value in intent.get("required_state_ids", []):
		var state_id := str(state_id_value)
		if not _to_bool(state_values.get(state_id, false)):
			return "必要状態 `%s` が未成立です。" % state_id

	var item_names := _item_names_by_id(scenario)
	var inventory: Array = snapshot.get("inventory", [])
	for item_id_value in intent.get("required_item_ids", []):
		var item_id := str(item_id_value)
		if not inventory.has(str(item_names.get(item_id, item_id))):
			return "必要所持品 `%s` がありません。" % item_id

	var lowered_input := user_text.to_lower()
	if _input_denies_intent(lowered_input, intent):
		return "入力文が行動の実行を否定しています。"
	# 通常行動はAIが自然文を意味分類済みです。システムは文字表記ではなく、
	# 現在地・人物・前提状態・所持品という正式条件だけを再検証します。
	if bool(intent.get("semantic_validation", false)):
		return ""
	for group_value in intent.get("input_keyword_groups", []):
		if not (group_value is Array):
			continue
		var group_matched := false
		for keyword_value in group_value:
			var keyword := str(keyword_value).to_lower()
			if not keyword.is_empty() and lowered_input.contains(keyword):
				group_matched = true
				break
		if not group_matched:
			return "入力文に必要な行動語が不足しています。"
	return ""


static func _input_denies_intent(lowered_input: String, intent: Dictionary) -> bool:
	# ----------------------------------------------------------
	# 単純な部分一致だけでは「探さない」も「探す」と誤認します。
	# 行動語の直後に日本語の否定表現がある場合と、明示的な中止表現を検出します。
	# ----------------------------------------------------------

	for explicit_denial in ["つもりはない", "つもりがない", "やめておく", "やめる", "中止する", "実行しない", "探さない", "捜さない", "さがさない", "調べない", "読まない", "鳴らさない", "ならさない", "壊さない", "破壊しない", "採取しない", "摘まない", "行かない", "移動しない", "去らない"]:
		if lowered_input.contains(explicit_denial):
			return true
	return false


static func _validate_state_updates(
	update_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	intent: Dictionary,
	action_mode: String,
	user_text: String
) -> Dictionary:
	# ----------------------------------------------------------
	# フラグや所持品は「その行動意図が許可したもの」だけを採用します。
	# IDが正しいだけでは通さないため、別の場所の手掛かりを一度に取得できません。
	# ----------------------------------------------------------

	action_mode = _normalize_action_mode(action_mode)
	var errors: Array = []
	var warnings: Array = []
	var cleaned := {
		"summary": "",
		"flags": [],
		"inventory_add": [],
		"inventory_remove": [],
		"memory_log_add": [],
		"selected_character_id": "",
		"requested_location_id": "",
		"location_updates": []
	}
	if not (update_value is Dictionary):
		return {"updates": cleaned, "errors": ["state_updates はDictionaryである必要があります。"], "warnings": warnings}

	var updates := update_value as Dictionary
	cleaned["summary"] = _bounded_string(updates.get("summary", ""), MAX_SUMMARY_CHARS)

	# 移動ターンでは、移動先だけを入力文からシステムが決定します。
	# AIが付けたフラグや記憶の有無で同じ移動入力の結果が変わることはありません。
	if action_mode == "move":
		var resolved_target := _resolve_location_id_from_input(user_text, scenario)
		if resolved_target.is_empty():
			errors.append("移動先を入力文から一意に特定できません。場所名を指定してください。")
		else:
			var movement_error := _movement_rejection_reason(resolved_target, scenario, snapshot, action_mode, user_text)
			if movement_error.is_empty():
				cleaned["requested_location_id"] = resolved_target
			else:
				errors.append(movement_error)
		return {"updates": cleaned, "errors": errors, "warnings": warnings}
	var state_definitions := _rows_by_id(scenario.get("state_definitions", []))
	var allowed_state_ids: Array = intent.get("state_updates", [])
	var flags_value: Variant = updates.get("flags", [])
	if not (flags_value is Array):
		errors.append("state_updates.flags はArrayである必要があります。")
	else:
		if (flags_value as Array).size() > MAX_FLAG_UPDATES:
			errors.append("1ターンのフラグ更新数が上限を超えています。")
		for flag_value in (flags_value as Array).slice(0, MAX_FLAG_UPDATES):
			if typeof(flag_value) != TYPE_DICTIONARY:
				errors.append("flags の各要素はDictionaryである必要があります。")
				continue
			var flag := flag_value as Dictionary
			var state_id := str(flag.get("id", "")).strip_edges()
			if not state_definitions.has(state_id):
				errors.append("未知の状態ID `%s` です。" % state_id)
				continue
			var definition := state_definitions[state_id] as Dictionary
			if str(definition.get("owner", "ai_proposed")) == "system":
				errors.append("system-owned状態 `%s` はAIから変更できません。" % state_id)
				continue
			if not allowed_state_ids.has(state_id):
				if bool(intent.get("drop_unauthorized_state_updates", false)):
					warnings.append("行動意図 `%s` に許可されていない状態 `%s` を破棄しました。" % [intent.get("id", "none"), state_id])
				else:
					errors.append("行動意図 `%s` は状態 `%s` を更新できません。" % [intent.get("id", "none"), state_id])
				continue
			var next_value := _to_bool(flag.get("value", false))
			if str(definition.get("mutation", "monotonic")) == "monotonic" and not next_value:
				errors.append("単調増加状態 `%s` をfalseへ戻すことはできません。" % state_id)
				continue
			(cleaned["flags"] as Array).append({
				"id": state_id,
				"value": next_value,
				"reason": _bounded_string(flag.get("reason", ""), MAX_REASON_CHARS)
			})

	var allowed_add_ids: Array = intent.get("inventory_add_item_ids", [])
	var add_result := _validate_inventory_rows(updates.get("inventory_add", []), allowed_add_ids, scenario, "追加")
	cleaned["inventory_add"] = add_result.get("items", [])
	for error in add_result.get("errors", []):
		errors.append(error)

	var allowed_remove_ids: Array = intent.get("inventory_remove_item_ids", [])
	var remove_result := _validate_inventory_rows(updates.get("inventory_remove", []), allowed_remove_ids, scenario, "削除")
	cleaned["inventory_remove"] = remove_result.get("items", [])
	for error in remove_result.get("errors", []):
		errors.append(error)

	var memory_value: Variant = updates.get("memory_log_add", [])
	if not (memory_value is Array):
		errors.append("memory_log_add はArrayである必要があります。")
	else:
		var memory_rows := memory_value as Array
		if memory_rows.size() > MAX_MEMORY_ROWS:
			errors.append("1ターンの長期記憶追加数が上限を超えています。")
		if not memory_rows.is_empty() and str(intent.get("id", "none")) in ["", "none"]:
			warnings.append("特別な進行がないターンの長期記憶提案を破棄しました。")
			memory_rows = []
		for memory_entry_value in memory_rows.slice(0, MAX_MEMORY_ROWS):
			if not (memory_entry_value is String):
				errors.append("memory_log_addの各要素は文字列である必要があります。")
				continue
			var memory_entry := (memory_entry_value as String).strip_edges()
			if memory_entry.is_empty():
				continue
			if memory_entry.length() > MAX_MEMORY_CHARS:
				errors.append("長期記憶が%s文字の上限を超えています。" % MAX_MEMORY_CHARS)
				continue
			if _contains_forbidden_meta(memory_entry, scenario):
				errors.append("長期記憶に内部メタ情報が含まれています。")
				continue
			(cleaned["memory_log_add"] as Array).append(memory_entry)

	if not str(updates.get("selected_character_id", "")).strip_edges().is_empty():
		warnings.append("会話相手のAI直接更新を破棄しました。UIまたは移動処理だけが変更できます。")
	if updates.get("location_updates", []) is Array and not (updates.get("location_updates", []) as Array).is_empty():
		warnings.append("場所アクセスのAI直接更新を破棄しました。シナリオ条件だけが変更できます。")

	var requested_location_id := str(updates.get("requested_location_id", updates.get("location_id", ""))).strip_edges()
	var movement_error := _movement_rejection_reason(requested_location_id, scenario, snapshot, action_mode, user_text)
	if not movement_error.is_empty():
		errors.append(movement_error)
	else:
		cleaned["requested_location_id"] = requested_location_id

	# 消費品はAIの配列記入に依存させません。成立した意図に定義された品を、
	# 検証前スナップショットで所持している場合に限り必ず削除候補へ入れます。
	var item_names := _item_names_by_id(scenario)
	var inventory: Array = snapshot.get("inventory", [])
	for consume_id_value in intent.get("consume_item_ids", []):
		var consume_id := str(consume_id_value)
		var consume_name := str(item_names.get(consume_id, consume_id))
		if inventory.has(consume_name) and not (cleaned["inventory_remove"] as Array).has(consume_name):
			(cleaned["inventory_remove"] as Array).append(consume_name)

	return {"updates": cleaned, "errors": errors, "warnings": warnings}


static func _movement_rejection_reason(
	target_id: String,
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String,
	user_text: String
) -> String:
	if target_id.is_empty():
		return ""
	if action_mode != "move":
		return "移動モード以外では requested_location_id を指定できません。"
	var locations := _rows_by_id(scenario.get("locations", []))
	if not locations.has(target_id):
		return "未知の移動先 `%s` です。" % target_id
	var target := locations[target_id] as Dictionary
	if not _input_mentions_row(user_text.to_lower(), target):
		return "入力文に移動先 `%s` が明示されていません。" % target_id
	var current_id := str(snapshot.get("current_location_id", ""))
	if target_id == current_id:
		return ""
	if not locations.has(current_id):
		return "現在地 `%s` がシナリオに存在しません。" % current_id
	var current := locations[current_id] as Dictionary
	if not (current.get("connected_location_ids", []) as Array).has(target_id):
		return "現在地 `%s` と移動先 `%s` は接続されていません。" % [current_id, target_id]
	return ""


static func _validate_inventory_rows(
	items_value: Variant,
	allowed_item_ids: Array,
	scenario: Dictionary,
	operation_label: String
) -> Dictionary:
	var errors: Array = []
	var items: Array = []
	if not (items_value is Array):
		return {"items": items, "errors": ["inventory_%s はArrayである必要があります。" % operation_label]}
	if (items_value as Array).size() > MAX_INVENTORY_UPDATES:
		errors.append("1ターンの所持品%s数が上限を超えています。" % operation_label)
	var item_rows := _rows_by_id(scenario.get("items", []))
	for item_value in (items_value as Array).slice(0, MAX_INVENTORY_UPDATES):
		var item_id := _resolve_item_id(str(item_value), scenario)
		if item_id.is_empty() or not item_rows.has(item_id):
			errors.append("未知の所持品 `%s` です。" % str(item_value))
			continue
		if not allowed_item_ids.has(item_id):
			errors.append("今回の行動では所持品 `%s` を%sできません。" % [item_id, operation_label])
			continue
		var item := item_rows[item_id] as Dictionary
		var item_name := str(item.get("name", item_id))
		if not items.has(item_name):
			items.append(item_name)
	return {"items": items, "errors": errors}


static func _sanitize_reply(
	reply_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String,
	errors: Array
) -> Dictionary:
	if not (reply_value is Dictionary):
		errors.append("assistant_reply はDictionaryである必要があります。")
		return {"speaker": "narrator", "text": ""}
	var expected_speaker := "AI相談" if action_mode == "consult" else "narrator"
	if _normalize_action_mode(action_mode) == "talk":
		var selected_id := str(snapshot.get("selected_character_id", ""))
		var available_ids: Array = snapshot.get("available_character_ids_at_current_location", [])
		var characters := _rows_by_id(scenario.get("core_characters", []))
		var dynamic_world := snapshot.get("dynamic_world", {}) as Dictionary
		for dynamic_value in dynamic_world.get("characters", []):
			if typeof(dynamic_value) == TYPE_DICTIONARY:
				var dynamic_character := dynamic_value as Dictionary
				var dynamic_id := str(dynamic_character.get("id", ""))
				if not dynamic_id.is_empty() and not characters.has(dynamic_id):
					characters[dynamic_id] = dynamic_character
		if not selected_id.is_empty() and available_ids.has(selected_id) and characters.has(selected_id):
			expected_speaker = str((characters[selected_id] as Dictionary).get("name", "narrator"))
	return {
		"speaker": expected_speaker,
		"text": _bounded_string((reply_value as Dictionary).get("text", ""), MAX_REPLY_CHARS)
	}


static func _normalize_presentation_for_mode(cleaned: Dictionary, action_mode: String, warnings: Array) -> void:
	# ----------------------------------------------------------
	# プレイヤー向け演出はモードごとに表示経路を一つへ限定します。
	# talk: NPC発言 + 必要なら補助地の文
	# act: 地の文1件だけ
	# move: システムの固定到着描写だけを後段で表示
	# consult: AI相談文だけ
	# ----------------------------------------------------------

	var reply := cleaned.get("assistant_reply", {}) as Dictionary
	var reply_text := str(reply.get("text", "")).strip_edges()
	var narration := str(cleaned.get("narration", "")).strip_edges()
	match _normalize_action_mode(action_mode):
		"move":
			if not reply_text.is_empty() or not narration.is_empty():
				warnings.append("移動時のAI演出候補を破棄し、シナリオの固定移動描写を使用しました。")
			cleaned["assistant_reply"] = {"speaker": "narrator", "text": ""}
			cleaned["narration"] = ""
		"act":
			# 行動結果はassistant_replyを優先し、空ならnarrationを使用します。
			# どちらもある場合でも二つを連続表示せず、一つの地の文に統一します。
			cleaned["assistant_reply"] = {"speaker": "narrator", "text": ""}
			cleaned["narration"] = reply_text if not reply_text.is_empty() else narration
		"consult":
			cleaned["narration"] = ""
		"talk":
			if _texts_are_effectively_duplicate(reply_text, narration):
				cleaned["narration"] = ""


static func _texts_are_effectively_duplicate(left: String, right: String) -> bool:
	if left.is_empty() or right.is_empty():
		return false
	var normalized_left := _normalize_comparison_text(left)
	var normalized_right := _normalize_comparison_text(right)
	return normalized_left == normalized_right or normalized_left.contains(normalized_right) or normalized_right.contains(normalized_left)


static func _normalize_comparison_text(text: String) -> String:
	var result := text.to_lower()
	for separator in [" ", "\t", "\r", "\n", "、", "。", ",", ".", "！", "!", "？", "?"]:
		result = result.replace(separator, "")
	return result


static func _payload_contains_mutation(payload: Dictionary) -> bool:
	var updates_value: Variant = payload.get("state_updates", {})
	if updates_value is Dictionary:
		var updates := updates_value as Dictionary
		for key in ["flags", "inventory_add", "inventory_remove", "memory_log_add", "location_updates"]:
			if updates.get(key, []) is Array and not (updates.get(key, []) as Array).is_empty():
				return true
		if not str(updates.get("selected_character_id", "")).is_empty() or not str(updates.get("requested_location_id", "")).is_empty():
			return true
	var action_value: Variant = payload.get("action_interpretation", {})
	if action_value is Dictionary and str((action_value as Dictionary).get("intent_id", "none")) not in ["", "none"]:
		return true
	var world_value: Variant = payload.get("world_updates", {})
	if world_value is Dictionary:
		for key in ["characters_add", "facts_add"]:
			if (world_value as Dictionary).get(key, []) is Array and not ((world_value as Dictionary).get(key, []) as Array).is_empty():
				return true
	var ending_value: Variant = payload.get("ending_judgment", {})
	return ending_value is Dictionary and not str((ending_value as Dictionary).get("candidate_id", "")).is_empty()


static func _payload_contains_non_movement_mutation(payload: Dictionary) -> bool:
	var updates_value: Variant = payload.get("state_updates", {})
	if updates_value is Dictionary:
		var updates := updates_value as Dictionary
		for key in ["flags", "inventory_add", "inventory_remove", "memory_log_add", "location_updates"]:
			var rows_value: Variant = updates.get(key, [])
			if rows_value is Array and not (rows_value as Array).is_empty():
				return true
	var world_value: Variant = payload.get("world_updates", {})
	if world_value is Dictionary:
		var world := world_value as Dictionary
		for key in ["characters_add", "facts_add"]:
			var rows_value: Variant = world.get(key, [])
			if rows_value is Array and not (rows_value as Array).is_empty():
				return true
	return false


static func _secret_reveal_errors(
	cleaned: Dictionary,
	original_payload: Dictionary,
	scenario: Dictionary,
	snapshot: Dictionary
) -> Array:
	# ----------------------------------------------------------
	# AIが参照できるtruthは演出判断用であり、未発見時にプレイヤーへ見せる情報ではありません。
	# シナリオごとのキーワード群と必要stateを照合し、秘密や内部メタ情報の漏洩を拒否します。
	# ----------------------------------------------------------

	var errors: Array = []
	var reply := cleaned.get("assistant_reply", {}) as Dictionary
	var updates_value: Variant = original_payload.get("state_updates", {})
	var summary := ""
	if updates_value is Dictionary:
		summary = str((updates_value as Dictionary).get("summary", ""))
	var extra_visible_parts: Array = []
	if updates_value is Dictionary:
		for memory_value in (updates_value as Dictionary).get("memory_log_add", []):
			extra_visible_parts.append(str(memory_value))
	var world_value: Variant = original_payload.get("world_updates", {})
	if world_value is Dictionary:
		for fact_value in (world_value as Dictionary).get("facts_add", []):
			if typeof(fact_value) == TYPE_DICTIONARY:
				extra_visible_parts.append(str((fact_value as Dictionary).get("text", "")))
	var visible_text := "%s\n%s\n%s\n%s" % [reply.get("text", ""), cleaned.get("narration", ""), summary, "\n".join(extra_visible_parts)]
	var lowered := visible_text.to_lower()
	for term_value in scenario.get("forbidden_meta_terms", []):
		var term := str(term_value).to_lower()
		if not term.is_empty() and lowered.contains(term):
			errors.append("AI応答に内部メタ情報 `%s` が含まれています。" % term_value)

	var state_values := (snapshot.get("flags", {}) as Dictionary).duplicate(true)
	var cleaned_updates := cleaned.get("state_updates", {}) as Dictionary
	for flag_value in cleaned_updates.get("flags", []):
		if typeof(flag_value) == TYPE_DICTIONARY:
			var flag := flag_value as Dictionary
			state_values[str(flag.get("id", ""))] = _to_bool(flag.get("value", false))
	for rule_value in scenario.get("secret_reveal_rules", []):
		if typeof(rule_value) != TYPE_DICTIONARY:
			continue
		var rule := rule_value as Dictionary
		var reveal_allowed := true
		for state_id_value in rule.get("required_state_ids", []):
			if not _to_bool(state_values.get(str(state_id_value), false)):
				reveal_allowed = false
				break
		var allowed_speaker_ids: Array = rule.get("allowed_speaker_ids", [])
		if reveal_allowed and not allowed_speaker_ids.is_empty():
			var speaker_id := str(snapshot.get("selected_character_id", ""))
			var visible_speaker := str(reply.get("speaker", ""))
			if visible_speaker in ["narrator", "AI相談"]:
				speaker_id = visible_speaker
			if not allowed_speaker_ids.has(speaker_id):
				reveal_allowed = false
		if reveal_allowed:
			continue
		var all_groups_matched := true
		for group_value in rule.get("blocked_keyword_groups", []):
			if not (group_value is Array):
				continue
			var group_matched := false
			for keyword_value in group_value:
				var keyword := str(keyword_value).to_lower()
				if not keyword.is_empty() and lowered.contains(keyword):
					group_matched = true
					break
			if not group_matched:
				all_groups_matched = false
				break
		if all_groups_matched:
			errors.append("未発見情報 `%s` を開示する応答は採用できません。" % rule.get("id", ""))
	return errors


static func _validate_payload_shape(payload: Dictionary, errors: Array) -> void:
	# ----------------------------------------------------------
	# str()やbool変換で壊れた型を黙って受け入れないための形式検証です。
	# 意味の検証より先に実行し、AI出力契約の曖昧さをなくします。
	# ----------------------------------------------------------

	_validate_dictionary_field(payload, "context_request", ["required_ids", "reason"], errors)
	_validate_dictionary_field(payload, "assistant_reply", ["speaker", "text"], errors)
	_validate_dictionary_field(payload, "state_updates", ["summary", "flags", "inventory_add", "inventory_remove", "memory_log_add", "selected_character_id", "requested_location_id", "location_updates"], errors)
	_validate_dictionary_field(payload, "world_updates", ["characters_add", "locations_add", "rumors_add", "facts_add"], errors, true)
	_validate_dictionary_field(payload, "action_interpretation", ["intent_id", "confidence", "reason", "execution_state", "target_ids", "parameters"], errors)
	_validate_dictionary_field(payload, "ending_judgment", ["candidate_id", "confidence", "reason", "epilogue"], errors)

	if payload.has("narration") and not (payload["narration"] is String):
		errors.append("narration は文字列である必要があります。")
	if payload.has("_raw_text") and not (payload["_raw_text"] is String):
		errors.append("_raw_text は文字列である必要があります。")

	var context_value: Variant = payload.get("context_request", {})
	if context_value is Dictionary:
		var context := context_value as Dictionary
		_validate_string_field(context, "reason", "context_request.reason", errors)
		_validate_string_array(context.get("required_ids", []), "context_request.required_ids", errors)

	var reply_value: Variant = payload.get("assistant_reply", {})
	if reply_value is Dictionary:
		_validate_string_field(reply_value as Dictionary, "speaker", "assistant_reply.speaker", errors)
		_validate_string_field(reply_value as Dictionary, "text", "assistant_reply.text", errors)

	var updates_value: Variant = payload.get("state_updates", {})
	if updates_value is Dictionary:
		var updates := updates_value as Dictionary
		for field_name in ["summary", "selected_character_id", "requested_location_id"]:
			_validate_string_field(updates, field_name, "state_updates.%s" % field_name, errors)
		for field_name in ["inventory_add", "inventory_remove", "memory_log_add"]:
			_validate_string_array(updates.get(field_name, []), "state_updates.%s" % field_name, errors)
		for field_name in ["flags", "location_updates"]:
			if updates.has(field_name) and not (updates[field_name] is Array):
				errors.append("state_updates.%s はArrayである必要があります。" % field_name)
		if updates.get("flags", []) is Array:
			for flag_value in updates.get("flags", []):
				if typeof(flag_value) != TYPE_DICTIONARY:
					continue
				var flag := flag_value as Dictionary
				_validate_allowed_keys(flag, ["id", "value", "reason"], "flags要素", errors)
				_validate_string_field(flag, "id", "flags.id", errors)
				_validate_string_field(flag, "reason", "flags.reason", errors)
				if flag.has("value") and not (flag["value"] is bool):
					errors.append("flags.value はboolである必要があります。")

	var action_value: Variant = payload.get("action_interpretation", {})
	if action_value is Dictionary:
		var action := action_value as Dictionary
		_validate_string_field(action, "intent_id", "action_interpretation.intent_id", errors)
		_validate_string_field(action, "reason", "action_interpretation.reason", errors)
		_validate_string_field(action, "execution_state", "action_interpretation.execution_state", errors)
		if action.has("target_ids"):
			_validate_string_array(action.get("target_ids", []), "action_interpretation.target_ids", errors)
		if action.has("parameters") and not (action["parameters"] is Dictionary):
			errors.append("action_interpretation.parameters はDictionaryである必要があります。")
		_validate_number_field(action, "confidence", "action_interpretation.confidence", errors)

	var ending_value: Variant = payload.get("ending_judgment", {})
	if ending_value is Dictionary:
		var ending := ending_value as Dictionary
		for field_name in ["candidate_id", "reason", "epilogue"]:
			_validate_string_field(ending, field_name, "ending_judgment.%s" % field_name, errors)
		_validate_number_field(ending, "confidence", "ending_judgment.confidence", errors)


static func _validate_dictionary_field(
	payload: Dictionary,
	field_name: String,
	allowed_keys: Array,
	errors: Array,
	optional: bool = false
) -> void:
	if not payload.has(field_name):
		if not optional:
			errors.append("必須項目 `%s` がありません。" % field_name)
		return
	if not (payload[field_name] is Dictionary):
		errors.append("%s はDictionaryである必要があります。" % field_name)
		return
	_validate_allowed_keys(payload[field_name] as Dictionary, allowed_keys, field_name, errors)


static func _validate_allowed_keys(value: Dictionary, allowed_keys: Array, label: String, errors: Array) -> void:
	for key_value in value.keys():
		if not allowed_keys.has(str(key_value)):
			errors.append("%sに未知の項目 `%s` があります。" % [label, key_value])


static func _validate_string_field(value: Dictionary, field_name: String, label: String, errors: Array) -> void:
	if value.has(field_name) and not (value[field_name] is String):
		errors.append("%s は文字列である必要があります。" % label)


static func _validate_number_field(value: Dictionary, field_name: String, label: String, errors: Array) -> void:
	if value.has(field_name) and not (value[field_name] is int) and not (value[field_name] is float):
		errors.append("%s は数値である必要があります。" % label)


static func _validate_string_array(value: Variant, label: String, errors: Array) -> void:
	if not (value is Array):
		errors.append("%s はArrayである必要があります。" % label)
		return
	for entry_value in value:
		if not (entry_value is String):
			errors.append("%s の各要素は文字列である必要があります。" % label)
			return


static func _contains_forbidden_meta(text: String, scenario: Dictionary) -> bool:
	var lowered := text.to_lower()
	for term_value in scenario.get("forbidden_meta_terms", []):
		var term := str(term_value).strip_edges().to_lower()
		if not term.is_empty() and lowered.contains(term):
			return true
	return false


static func _rows_by_id(rows_value: Variant) -> Dictionary:
	var result := {}
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if typeof(row_value) != TYPE_DICTIONARY:
			continue
		var row := row_value as Dictionary
		var id := str(row.get("id", ""))
		if not id.is_empty():
			result[id] = row
	return result


static func _item_names_by_id(scenario: Dictionary) -> Dictionary:
	var result := {}
	for item_value in scenario.get("items", []):
		if typeof(item_value) == TYPE_DICTIONARY:
			var item := item_value as Dictionary
			result[str(item.get("id", ""))] = str(item.get("name", item.get("id", "")))
	return result


static func _resolve_item_id(raw_value: String, scenario: Dictionary) -> String:
	var lowered := raw_value.strip_edges().to_lower()
	for item_value in scenario.get("items", []):
		if typeof(item_value) != TYPE_DICTIONARY:
			continue
		var item := item_value as Dictionary
		for candidate in [item.get("id", ""), item.get("name", "")]:
			if str(candidate).strip_edges().to_lower() == lowered:
				return str(item.get("id", ""))
		for alias_value in item.get("aliases", []):
			if str(alias_value).strip_edges().to_lower() == lowered:
				return str(item.get("id", ""))
	return ""


static func _input_mentions_row(lowered_input: String, row: Dictionary) -> bool:
	for candidate in [row.get("id", ""), row.get("name", "")]:
		var candidate_text := str(candidate).strip_edges().to_lower()
		if not candidate_text.is_empty() and lowered_input.contains(candidate_text):
			return true
	for alias_value in row.get("aliases", []):
		var alias := str(alias_value).strip_edges().to_lower()
		if not alias.is_empty() and lowered_input.contains(alias):
			return true
	return false


static func _input_matches_groups(lowered_input: String, groups_value: Variant) -> bool:
	if not (groups_value is Array):
		return false
	for group_value in groups_value:
		if not (group_value is Array):
			return false
		var matched := false
		for keyword_value in group_value:
			var keyword := str(keyword_value).to_lower()
			if not keyword.is_empty() and lowered_input.contains(keyword):
				matched = true
				break
		if not matched:
			return false
	return true


static func _resolve_location_id_from_input(user_text: String, scenario: Dictionary) -> String:
	var lowered_input := user_text.to_lower()
	var matches: Array = []
	for location_value in scenario.get("locations", []):
		if typeof(location_value) != TYPE_DICTIONARY:
			continue
		var location := location_value as Dictionary
		if _input_mentions_row(lowered_input, location):
			matches.append(str(location.get("id", "")))
	return str(matches[0]) if matches.size() == 1 else ""


static func _normalize_action_mode(action_mode: String) -> String:
	# v2以前のセーブとデバッグ入力だけはinspectを受け入れ、現在のactへ統合します。
	return "act" if action_mode == "inspect" else action_mode


static func _bounded_string(value: Variant, maximum: int) -> String:
	var text := str(value).strip_edges()
	return text if text.length() <= maximum else text.substr(0, maximum)


static func _to_bool(value: Variant) -> bool:
	if value is bool:
		return value
	if value is int:
		return value != 0
	if value is float:
		return value != 0.0
	return str(value).strip_edges().to_lower() in ["true", "1", "yes"]


static func _empty_payload() -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": ""},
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
		"world_updates": DynamicWorldValidatorScript.empty_updates(),
		"action_interpretation": {"intent_id": "none", "confidence": 0.0, "reason": "", "execution_state": "question", "target_ids": [], "parameters": {}},
		"ending_judgment": {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
	}


static func _result(ok: bool, payload: Dictionary, errors: Array, warnings: Array) -> Dictionary:
	return {"ok": ok, "payload": payload, "errors": errors, "warnings": warnings}
