extends RefCounted
class_name DynamicWorldValidator


# ==========================================================
# 動的世界更新の検証境界
# AIが提案したモブや物語上の事実を、シナリオの固定設定と衝突しない形へ整えます。
# ==========================================================


const MAX_CHARACTER_ADDITIONS_PER_TURN := 2
const MAX_LOCATION_ADDITIONS_PER_TURN := 1
const MAX_RUMOR_ADDITIONS_PER_TURN := 2
const MAX_FACT_ADDITIONS_PER_TURN := 4
const MAX_ID_CHARS := 64
const MAX_NAME_CHARS := 40
const MAX_ROLE_CHARS := 40
const MAX_PROFILE_CHARS := 400
const MAX_FACT_CHARS := 300
const MAX_LIST_ROWS := 12
const MAX_LIST_TEXT_CHARS := 100


static func empty_updates() -> Dictionary:
	return {
		"characters_add": [],
		"locations_add": [],
		"rumors_add": [],
		"facts_add": []
	}


static func validate_updates(
	updates_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String,
	intent_id: String
) -> Dictionary:
	# ----------------------------------------------------------
	# 動的追加は、読み取り専用相談や意味分類されていないターンでは受理しません。
	# これにより、単なる雑談から人物や事実が勝手に増えることを防ぎます。
	# ----------------------------------------------------------

	var cleaned := empty_updates()
	var errors: Array = []
	if not (updates_value is Dictionary):
		return _result(false, cleaned, ["world_updates はDictionaryである必要があります。"])

	var updates := updates_value as Dictionary
	for key_value in updates.keys():
		if not ["characters_add", "locations_add", "rumors_add", "facts_add"].has(str(key_value)):
			errors.append("world_updatesに未知の項目 `%s` があります。" % key_value)
	if _has_rows(updates.get("facts_add", [])):
		errors.append("新形式では自由文の動的事実を追加できません。固定knowledge IDへ紐づくrumors_addを使用してください。")

	var has_updates := _has_rows(updates.get("characters_add", [])) \
		or _has_rows(updates.get("locations_add", [])) \
		or _has_rows(updates.get("rumors_add", []))
	if has_updates and (action_mode == "consult" or intent_id in ["", "none"]):
		errors.append("動的世界の更新には、検証済みの行動意図が必要です。")

	_validate_characters(updates.get("characters_add", []), scenario, snapshot, cleaned, errors)
	_validate_locations(updates.get("locations_add", []), scenario, snapshot, cleaned, errors)
	_validate_rumors(updates.get("rumors_add", []), scenario, snapshot, cleaned, errors)
	return _result(errors.is_empty(), cleaned, errors)


static func validate_saved_world(world_value: Variant, scenario: Dictionary, snapshot: Dictionary) -> Dictionary:
	# ----------------------------------------------------------
	# セーブファイルは外部入力なので、生成時と同じ方針を1件ずつ再適用します。
	# 保存済みの補助人物・補助場所・真実の噂にも生成時と同じ制限を再適用します。
	# ----------------------------------------------------------

	var cleaned_world := {
		"characters": [],
		"locations": [],
		"items": [],
		"organizations": [],
		"facts": [],
		"rumors": []
	}
	var errors: Array = []
	if not (world_value is Dictionary):
		return {"ok": false, "world": cleaned_world, "errors": ["dynamic_world はDictionaryである必要があります。"]}
	var world := world_value as Dictionary
	for supported_section in ["characters", "locations", "rumors"]:
		if not (world.get(supported_section, []) is Array):
			errors.append("dynamic_world.%s はArrayである必要があります。" % supported_section)
	for unsupported_section in ["items", "organizations", "facts"]:
		var unsupported_value: Variant = world.get(unsupported_section, [])
		if not (unsupported_value is Array):
			errors.append("dynamic_world.%s はArrayである必要があります。" % unsupported_section)
		elif not (unsupported_value as Array).is_empty():
			errors.append("dynamic_world.%s は現在のデモでは未対応です。" % unsupported_section)

	var working_snapshot := snapshot.duplicate(true)
	working_snapshot["dynamic_world"] = cleaned_world
	for location_value in world.get("locations", []):
		if location_value is Dictionary:
			var saved_location := location_value as Dictionary
			var saved_connections: Variant = saved_location.get("connected_location_ids", [])
			if saved_connections is Array and not (saved_connections as Array).is_empty():
				working_snapshot["current_location_id"] = str((saved_connections as Array)[0])
		var result := validate_updates({"characters_add": [], "locations_add": [location_value], "rumors_add": []}, scenario, working_snapshot, "act", "emergent_action")
		if not bool(result.get("ok", false)):
			for error_value in result.get("errors", []):
				errors.append(error_value)
			continue
		var additions: Array = (result.get("updates", {}) as Dictionary).get("locations_add", [])
		(cleaned_world["locations"] as Array).append_array(additions)
		(working_snapshot["dynamic_world"] as Dictionary)["locations"] = (cleaned_world["locations"] as Array).duplicate(true)

	for character_value in world.get("characters", []):
		if typeof(character_value) == TYPE_DICTIONARY:
			var saved_character := character_value as Dictionary
			var saved_locations: Variant = saved_character.get("available_location_ids", [])
			if saved_locations is Array and not (saved_locations as Array).is_empty():
				working_snapshot["current_location_id"] = str((saved_locations as Array)[0])
			else:
				working_snapshot["current_location_id"] = str(saved_character.get("location_id", snapshot.get("current_location_id", "")))
		var result := validate_updates({"characters_add": [character_value], "locations_add": [], "rumors_add": []}, scenario, working_snapshot, "act", "emergent_action")
		if not bool(result.get("ok", false)):
			for error_value in result.get("errors", []):
				errors.append(error_value)
			continue
		var additions: Array = (result.get("updates", {}) as Dictionary).get("characters_add", [])
		(cleaned_world["characters"] as Array).append_array(additions)
		(working_snapshot["dynamic_world"] as Dictionary)["characters"] = (cleaned_world["characters"] as Array).duplicate(true)

	for rumor_value in world.get("rumors", []):
		if rumor_value is Dictionary:
			working_snapshot["selected_character_id"] = str((rumor_value as Dictionary).get("source_character_id", ""))
		var result := validate_updates({"characters_add": [], "locations_add": [], "rumors_add": [rumor_value]}, scenario, working_snapshot, "act", "emergent_action")
		if not bool(result.get("ok", false)):
			for error_value in result.get("errors", []):
				errors.append(error_value)
			continue
		var additions: Array = (result.get("updates", {}) as Dictionary).get("rumors_add", [])
		(cleaned_world["rumors"] as Array).append_array(additions)
	return {"ok": errors.is_empty(), "world": cleaned_world, "errors": errors}


static func _validate_characters(
	rows_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	cleaned: Dictionary,
	errors: Array
) -> void:
	if not (rows_value is Array):
		errors.append("world_updates.characters_add はArrayである必要があります。")
		return
	var rows := rows_value as Array
	if rows.size() > MAX_CHARACTER_ADDITIONS_PER_TURN:
		errors.append("1ターンに追加できる動的人物は%s人までです。" % MAX_CHARACTER_ADDITIONS_PER_TURN)

	var policy := scenario.get("dynamic_entity_policy", {}) as Dictionary
	if not bool(policy.get("characters_enabled", false)) and not rows.is_empty():
		errors.append("このシナリオでは動的人物を生成できません。")
		return

	var existing_dynamic := _dynamic_rows(snapshot, "characters")
	var maximum := int(policy.get("maximum_active_characters", 0))
	if maximum >= 0 and existing_dynamic.size() + rows.size() > maximum:
		errors.append("動的人物数がシナリオ上限%s人を超えます。" % maximum)

	var reserved_ids := _all_reserved_ids(scenario, snapshot)
	var known_location_ids := _ids_from_rows(scenario.get("locations", []))
	for dynamic_location_id in _ids_from_rows(_dynamic_rows(snapshot, "locations")).keys():
		known_location_ids[dynamic_location_id] = true
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var allowed_roles: Array = policy.get("allowed_roles", [])
	var forbidden_roles: Array = policy.get("forbidden_roles", [])

	for row_value in rows.slice(0, MAX_CHARACTER_ADDITIONS_PER_TURN):
		if typeof(row_value) != TYPE_DICTIONARY:
			errors.append("characters_addの各要素はDictionaryである必要があります。")
			continue
		var row := row_value as Dictionary
		_validate_keys(row, ["id", "name", "role", "profile", "summary", "location_id", "available_location_ids", "aliases", "tags", "related_ids", "knowledge_scope", "knowledge_ids", "generated_turn"], "動的人物", errors)
		var entity_id := _bounded_text(row.get("id", ""), MAX_ID_CHARS)
		var name := _bounded_text(row.get("name", ""), MAX_NAME_CHARS)
		var role := _bounded_text(row.get("role", ""), MAX_ROLE_CHARS)
		var location_id := _bounded_text(row.get("location_id", ""), MAX_ID_CHARS)
		if location_id.is_empty() and row.get("available_location_ids", []) is Array and not (row.get("available_location_ids", []) as Array).is_empty():
			location_id = _bounded_text((row.get("available_location_ids", []) as Array)[0], MAX_ID_CHARS)
		if not _is_dynamic_id(entity_id):
			errors.append("動的人物ID `%s` は `dyn_` から始まる英数字IDにしてください。" % entity_id)
			continue
		if reserved_ids.has(entity_id):
			errors.append("動的人物ID `%s` は既存エンティティと重複しています。" % entity_id)
			continue
		if name.is_empty() or role.is_empty():
			errors.append("動的人物 `%s` にはnameとroleが必要です。" % entity_id)
			continue
		var character_description := "%s\n%s\n%s" % [
			str(row.get("profile", "")),
			str(row.get("summary", "")),
			JSON.stringify(row.get("knowledge_scope", []))
		]
		if _contains_protected_story_reference(character_description, scenario):
			errors.append("動的人物 `%s` の設定に主要人物・核心情報・キーアイテムを含められません。" % entity_id)
			continue
		if not allowed_roles.is_empty() and not allowed_roles.has(role):
			errors.append("役割 `%s` は動的人物へ許可されていません。" % role)
			continue
		if _contains_forbidden_role(role, forbidden_roles):
			errors.append("役割 `%s` はシナリオ上の禁止役割です。" % role)
			continue
		if not known_location_ids.has(location_id):
			errors.append("動的人物 `%s` の場所 `%s` は存在しません。" % [entity_id, location_id])
			continue
		if location_id != current_location_id:
			errors.append("動的人物 `%s` は現在地 `%s` にだけ新規登場できます。" % [entity_id, current_location_id])
			continue

		var cleaned_row := {
			"id": entity_id,
			"name": name,
			"role": role,
			"profile": _bounded_text(row.get("profile", ""), MAX_PROFILE_CHARS),
			"summary": _bounded_text(row.get("summary", ""), MAX_PROFILE_CHARS),
			"available_location_ids": [location_id],
			"aliases": _clean_text_list(row.get("aliases", [])),
			"tags": _clean_text_list(row.get("tags", [])),
			"related_ids": _clean_reference_list(row.get("related_ids", []), reserved_ids),
			"knowledge_scope": _clean_text_list(row.get("knowledge_scope", [])),
			"knowledge_ids": _clean_discovered_knowledge_ids(row.get("knowledge_ids", []), scenario, snapshot),
			"generated_turn": int(snapshot.get("turn_count", 0)) + 1
		}
		(cleaned["characters_add"] as Array).append(cleaned_row)
		reserved_ids[entity_id] = true


static func _validate_locations(
	rows_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	cleaned: Dictionary,
	errors: Array
) -> void:
	if not (rows_value is Array):
		errors.append("world_updates.locations_add はArrayである必要があります。")
		return
	var rows := rows_value as Array
	if rows.size() > MAX_LOCATION_ADDITIONS_PER_TURN:
		errors.append("1ターンに追加できる補助場所は%s件までです。" % MAX_LOCATION_ADDITIONS_PER_TURN)
	var policy := (scenario.get("generation_policy", {}) as Dictionary).get("dynamic_locations", {}) as Dictionary
	if not bool(policy.get("enabled", false)) and not rows.is_empty():
		errors.append("このシナリオでは補助場所を生成できません。")
		return
	var maximum := int(policy.get("maximum_active", 0))
	if maximum >= 0 and _dynamic_rows(snapshot, "locations").size() + rows.size() > maximum:
		errors.append("補助場所数がシナリオ上限%s件を超えます。" % maximum)

	var reserved_ids := _all_reserved_ids(scenario, snapshot)
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var known_location_ids := _ids_from_rows(scenario.get("locations", []))
	for dynamic_location_value in _dynamic_rows(snapshot, "locations"):
		if dynamic_location_value is Dictionary:
			known_location_ids[str((dynamic_location_value as Dictionary).get("id", ""))] = true
	for row_value in rows.slice(0, MAX_LOCATION_ADDITIONS_PER_TURN):
		if typeof(row_value) != TYPE_DICTIONARY:
			errors.append("locations_addの各要素はDictionaryである必要があります。")
			continue
		var row := row_value as Dictionary
		_validate_keys(row, ["id", "name", "description", "summary", "connected_location_ids", "visible_features", "atmosphere", "aliases", "tags", "related_ids", "generated_turn"], "補助場所", errors)
		var location_id := _bounded_text(row.get("id", ""), MAX_ID_CHARS)
		var name := _bounded_text(row.get("name", ""), MAX_NAME_CHARS)
		var description := _bounded_text(row.get("description", ""), MAX_PROFILE_CHARS)
		if not _is_dynamic_id(location_id):
			errors.append("補助場所ID `%s` は `dyn_` から始まる英数字IDにしてください。" % location_id)
			continue
		if reserved_ids.has(location_id):
			errors.append("補助場所ID `%s` は既存IDと重複しています。" % location_id)
			continue
		if name.is_empty() or description.is_empty():
			errors.append("補助場所 `%s` にはnameとdescriptionが必要です。" % location_id)
			continue
		var location_description := "%s\n%s\n%s" % [
			description,
			str(row.get("summary", "")),
			JSON.stringify(row.get("visible_features", []))
		]
		if _contains_protected_story_reference(location_description, scenario):
			errors.append("補助場所 `%s` の設定に主要人物・核心情報・キーアイテムを含められません。" % location_id)
			continue
		var connected_ids := _clean_reference_list(row.get("connected_location_ids", []), known_location_ids)
		if not connected_ids.has(current_location_id):
			errors.append("補助場所 `%s` は生成時の現在地 `%s` と接続してください。" % [location_id, current_location_id])
			continue
		(cleaned["locations_add"] as Array).append({
			"id": location_id,
			"name": name,
			"description": description,
			"summary": _bounded_text(row.get("summary", ""), MAX_PROFILE_CHARS),
			"connected_location_ids": connected_ids,
			"visible_features": _clean_text_list(row.get("visible_features", [])),
			"atmosphere": _bounded_text(row.get("atmosphere", ""), MAX_PROFILE_CHARS),
			"aliases": _clean_text_list(row.get("aliases", [])),
			"tags": _clean_text_list(row.get("tags", [])),
			"related_ids": _clean_reference_list(row.get("related_ids", []), reserved_ids),
			"initial_access": {"known": true, "route_known": true, "unlocked": true},
			"is_story_core": false,
			"generated_turn": int(snapshot.get("turn_count", 0)) + 1
		})
		reserved_ids[location_id] = true


static func _validate_rumors(
	rows_value: Variant,
	scenario: Dictionary,
	snapshot: Dictionary,
	cleaned: Dictionary,
	errors: Array
) -> void:
	if not (rows_value is Array):
		errors.append("world_updates.rumors_add はArrayである必要があります。")
		return
	var rows := rows_value as Array
	if rows.size() > MAX_RUMOR_ADDITIONS_PER_TURN:
		errors.append("1ターンに追加できる噂は%s件までです。" % MAX_RUMOR_ADDITIONS_PER_TURN)
	var policy := (scenario.get("generation_policy", {}) as Dictionary).get("dynamic_rumors", {}) as Dictionary
	if not bool(policy.get("enabled", false)) and not rows.is_empty():
		errors.append("このシナリオでは動的な噂を生成できません。")
		return
	var maximum := int(policy.get("maximum_active", 0))
	if maximum >= 0 and _dynamic_rows(snapshot, "rumors").size() + rows.size() > maximum:
		errors.append("動的な噂数がシナリオ上限%s件を超えます。" % maximum)
	var reserved_ids := _all_reserved_ids(scenario, snapshot)
	var knowledge_by_id := _rows_by_id(scenario.get("knowledge_entries", []))
	var discovered: Array = snapshot.get("discovered_knowledge_ids", [])
	for row_value in rows.slice(0, MAX_RUMOR_ADDITIONS_PER_TURN):
		if not (row_value is Dictionary):
			errors.append("rumors_addの各要素はDictionaryである必要があります。")
			continue
		var row := row_value as Dictionary
		_validate_keys(row, ["id", "knowledge_id", "source_character_id", "summary", "related_ids", "generated_turn"], "動的な噂", errors)
		var rumor_id := _bounded_text(row.get("id", ""), MAX_ID_CHARS)
		var knowledge_id := _bounded_text(row.get("knowledge_id", ""), MAX_ID_CHARS)
		if not _is_dynamic_id(rumor_id) or reserved_ids.has(rumor_id):
			errors.append("動的な噂ID `%s` は未使用のdyn_ IDにしてください。" % rumor_id)
			continue
		if not knowledge_by_id.has(knowledge_id):
			errors.append("動的な噂 `%s` は固定knowledge IDを参照してください。" % rumor_id)
			continue
		var knowledge := knowledge_by_id[knowledge_id] as Dictionary
		if bool(knowledge.get("core", false)) and not discovered.has(knowledge_id):
			errors.append("未発見のcore knowledge `%s` を動的な噂から取得できません。" % knowledge_id)
			continue
		if not discovered.has(knowledge_id) and not bool(knowledge.get("dynamic_sources_allowed", false)):
			errors.append("knowledge `%s` は動的な噂の元として許可されていません。" % knowledge_id)
			continue
		var source_character_id := _bounded_text(row.get("source_character_id", ""), MAX_ID_CHARS)
		if source_character_id.is_empty() or source_character_id != str(snapshot.get("selected_character_id", "")):
			errors.append("動的な噂 `%s` の情報源は現在の会話相手である必要があります。" % rumor_id)
			continue
		(cleaned["rumors_add"] as Array).append({
			"id": rumor_id,
			"knowledge_id": knowledge_id,
			"source_character_id": source_character_id,
			# AIの自由文は保存せず、固定台帳の本文を正規化された噂内容にします。
			"summary": _bounded_text(knowledge.get("content", ""), MAX_FACT_CHARS),
			"truth_relation": "canonical",
			"related_ids": _clean_reference_list(row.get("related_ids", []), reserved_ids),
			"generated_turn": int(snapshot.get("turn_count", 0)) + 1
		})
		reserved_ids[rumor_id] = true


static func _all_reserved_ids(scenario: Dictionary, snapshot: Dictionary) -> Dictionary:
	var result := {}
	for section_name in ["locations", "core_characters", "items", "clues", "knowledge_entries", "story_arcs", "story_beats", "endings", "action_intents", "state_definitions"]:
		for id_value in _ids_from_rows(scenario.get(section_name, [])).keys():
			result[id_value] = true
	var dynamic_world := snapshot.get("dynamic_world", {}) as Dictionary
	for section_name in ["characters", "locations", "items", "organizations", "facts", "rumors"]:
		for id_value in _ids_from_rows(dynamic_world.get(section_name, [])).keys():
			result[id_value] = true
	return result


static func _dynamic_rows(snapshot: Dictionary, section_name: String) -> Array:
	var dynamic_world := snapshot.get("dynamic_world", {}) as Dictionary
	var rows_value: Variant = dynamic_world.get(section_name, [])
	return rows_value as Array if rows_value is Array else []


static func _ids_from_rows(rows_value: Variant) -> Dictionary:
	var result := {}
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if typeof(row_value) == TYPE_DICTIONARY:
			var entity_id := str((row_value as Dictionary).get("id", "")).strip_edges()
			if not entity_id.is_empty():
				result[entity_id] = true
	return result


static func _rows_by_id(rows_value: Variant) -> Dictionary:
	var result := {}
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if row_value is Dictionary:
			var row := row_value as Dictionary
			var row_id := str(row.get("id", "")).strip_edges()
			if not row_id.is_empty():
				result[row_id] = row
	return result


static func _clean_reference_list(value: Variant, allowed_ids: Dictionary) -> Array:
	var result: Array = []
	if not (value is Array):
		return result
	for entry_value in (value as Array).slice(0, MAX_LIST_ROWS):
		var entry := _bounded_text(entry_value, MAX_ID_CHARS)
		if allowed_ids.has(entry) and not result.has(entry):
			result.append(entry)
	return result


static func _clean_discovered_knowledge_ids(value: Variant, scenario: Dictionary, snapshot: Dictionary) -> Array:
	# 動的人物は未発見の核心情報を初登場時から知ることができません。
	# 既にプレイヤーへ公開済みの知識だけなら、会話の言い換え元として保持できます。
	var result: Array = []
	if not (value is Array):
		return result
	var known_knowledge := _ids_from_rows(scenario.get("knowledge_entries", []))
	var discovered: Array = snapshot.get("discovered_knowledge_ids", [])
	for knowledge_id_value in (value as Array).slice(0, MAX_LIST_ROWS):
		var knowledge_id := _bounded_text(knowledge_id_value, MAX_ID_CHARS)
		if known_knowledge.has(knowledge_id) and discovered.has(knowledge_id) and not result.has(knowledge_id):
			result.append(knowledge_id)
	return result


static func _clean_text_list(value: Variant) -> Array:
	var result: Array = []
	if not (value is Array):
		return result
	for entry_value in (value as Array).slice(0, MAX_LIST_ROWS):
		var entry := _bounded_text(entry_value, MAX_LIST_TEXT_CHARS)
		if not entry.is_empty() and not result.has(entry):
			result.append(entry)
	return result


static func _validate_keys(row: Dictionary, allowed_keys: Array, label: String, errors: Array) -> void:
	for key_value in row.keys():
		if not allowed_keys.has(str(key_value)):
			errors.append("%sに未知の項目 `%s` があります。" % [label, key_value])


static func _contains_forbidden_role(role: String, forbidden_roles: Array) -> bool:
	var lowered := role.to_lower()
	for forbidden_value in forbidden_roles:
		var forbidden := str(forbidden_value).strip_edges().to_lower()
		if not forbidden.is_empty() and lowered.contains(forbidden):
			return true
	return false


static func _contains_forbidden_text(value: String, scenario: Dictionary) -> bool:
	var lowered := value.to_lower()
	for term_value in scenario.get("forbidden_meta_terms", []):
		var term := str(term_value).strip_edges().to_lower()
		if not term.is_empty() and lowered.contains(term):
			return true
	return false


static func _contains_protected_story_reference(value: String, scenario: Dictionary) -> bool:
	# ----------------------------------------------------------
	# 自由文の完全な意味矛盾検査はできないため、動的設定で触れる必要のない
	# 主要人物、キーアイテム、核心用語を保守的に禁止します。
	# 既知情報を話す場合はprofileへ書かず、検証済みknowledge_idsを使います。
	# ----------------------------------------------------------

	var lowered := value.to_lower()
	for section_name in ["core_characters", "items"]:
		for row_value in scenario.get(section_name, []):
			if not (row_value is Dictionary):
				continue
			var protected_name := str((row_value as Dictionary).get("name", "")).strip_edges().to_lower()
			if protected_name.length() >= 2 and lowered.contains(protected_name):
				return true
	for location_value in scenario.get("locations", []):
		if not (location_value is Dictionary) or not bool((location_value as Dictionary).get("is_story_core", false)):
			continue
		var protected_location_name := str((location_value as Dictionary).get("name", "")).strip_edges().to_lower()
		if protected_location_name.length() >= 2 and lowered.contains(protected_location_name):
			return true
	for protected_term in ["封印", "儀式", "真相", "霧の核", "三度鳴ら"]:
		if lowered.contains(protected_term):
			return true
	return false


static func _is_dynamic_id(value: String) -> bool:
	if not value.begins_with("dyn_") or value.length() > MAX_ID_CHARS:
		return false
	for index in range(value.length()):
		var character := value.substr(index, 1).to_lower()
		if not "abcdefghijklmnopqrstuvwxyz0123456789_".contains(character):
			return false
	return true


static func _bounded_text(value: Variant, maximum: int) -> String:
	if not (value is String):
		return ""
	var text := (value as String).strip_edges()
	return text if text.length() <= maximum else text.substr(0, maximum)


static func _has_rows(value: Variant) -> bool:
	return value is Array and not (value as Array).is_empty()


static func _result(ok: bool, updates: Dictionary, errors: Array) -> Dictionary:
	return {"ok": ok, "updates": updates, "errors": errors}
