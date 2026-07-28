extends RefCounted
class_name ScenarioLoader


# ==========================================================
# シナリオJSONローダー
# 物語固有データを読み込み、ゲーム開始前に参照整合性を確認します。
# ==========================================================


const REQUIRED_ARRAY_SECTIONS := [
	"state_definitions",
	"locations",
	"core_characters",
	"knowledge_entries",
	"action_intents",
	"clues",
	"story_arcs",
	"story_beats",
	"endings"
]
const MIN_SCHEMA_VERSION := 3
const ACTION_MODES := ["talk", "act", "move", "inspect", "consult"]
const SCHEMA_DOCUMENT_PATH := "res://data/scenario_schema.json"


static func load_scenario(path: String) -> Dictionary:
	# ----------------------------------------------------------
	# JSONファイルを読み込み、検証結果とデータをまとめて返します。
	# 呼び出し側は `ok` を確認してから `data` を利用します。
	# ----------------------------------------------------------

	if not FileAccess.file_exists(path):
		return _result(false, {}, ["シナリオファイルがありません: %s" % path])

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _result(false, {}, ["シナリオファイルを開けません: %s" % path])

	var parser := JSON.new()
	var parse_error := parser.parse(file.get_as_text())
	if parse_error != OK:
		return _result(false, {}, [
			"シナリオJSONの解析に失敗しました: line=%s message=%s" % [
				parser.get_error_line(),
				parser.get_error_message()
			]
		])

	if typeof(parser.data) != TYPE_DICTIONARY:
		return _result(false, {}, ["シナリオJSONのルートはDictionaryである必要があります。"])

	var scenario := parser.data as Dictionary
	var errors := validate_scenario(scenario)
	return _result(errors.is_empty(), scenario, errors)


static func validate_scenario(scenario: Dictionary) -> Array:
	# ----------------------------------------------------------
	# AI生成データでも最低限安全に読み込めるよう、
	# 必須セクション、ID重複、主要なID参照を検証します。
	# 物語として面白いかどうかはここでは判定しません。
	# ----------------------------------------------------------

	var errors: Array = []
	for schema_error in _validate_with_schema_document(scenario):
		errors.append(schema_error)
	if int(scenario.get("schema_version", 0)) < MIN_SCHEMA_VERSION:
		errors.append("schema_version は%s以上である必要があります。古いセーブは新形式へ移行してください。" % MIN_SCHEMA_VERSION)

	for section_name in ["scenario", "initial_state", "world", "truth", "generation_policy", "director_policy"]:
		if typeof(scenario.get(section_name, null)) != TYPE_DICTIONARY:
			errors.append("%s はDictionaryである必要があります。" % section_name)

	for section_name in REQUIRED_ARRAY_SECTIONS:
		if not (scenario.get(section_name, null) is Array):
			errors.append("%s はArrayである必要があります。" % section_name)

	if not errors.is_empty():
		return errors

	var location_ids := _collect_unique_ids(scenario["locations"], "locations", errors)
	var character_ids := _collect_unique_ids(scenario["core_characters"], "core_characters", errors)
	var knowledge_ids := _collect_unique_ids(scenario["knowledge_entries"], "knowledge_entries", errors)
	var state_ids := _collect_unique_ids(scenario["state_definitions"], "state_definitions", errors)
	var action_ids := _collect_unique_ids(scenario["action_intents"], "action_intents", errors)
	var item_ids := _collect_unique_ids(scenario.get("items", []), "items", errors)
	var story_object_ids := _collect_unique_ids(scenario.get("story_objects", []), "story_objects", errors)
	var clue_ids := _collect_unique_ids(scenario["clues"], "clues", errors)
	_collect_unique_ids(scenario["story_arcs"], "story_arcs", errors)
	_collect_unique_ids(scenario["story_beats"], "story_beats", errors)
	_collect_unique_ids(scenario.get("guidance_rules", []), "guidance_rules", errors)
	var ending_ids := _collect_unique_ids(scenario["endings"], "endings", errors)

	var initial_state := scenario["initial_state"] as Dictionary
	var initial_location_id := str(initial_state.get("current_location_id", ""))
	if not location_ids.has(initial_location_id):
		errors.append("initial_state.current_location_id がlocationsに存在しません: %s" % initial_location_id)

	var initial_character_id := str(initial_state.get("selected_character_id", ""))
	if not initial_character_id.is_empty() and not character_ids.has(initial_character_id):
		errors.append("initial_state.selected_character_id がcore_charactersに存在しません: %s" % initial_character_id)
	for item_id_value in initial_state.get("inventory", []):
		if not item_ids.has(str(item_id_value)):
			errors.append("initial_state.inventory が未知のitem `%s`を参照しています。" % item_id_value)
	if not (initial_state.get("memory_log", []) is Array):
		errors.append("initial_state.memory_log はArrayである必要があります。")
	for visited_location_id_value in initial_state.get("visited_location_ids", []):
		if not location_ids.has(str(visited_location_id_value)):
			errors.append("initial_state.visited_location_ids が未知の場所 `%s`を参照しています。" % visited_location_id_value)
	for knowledge_id_value in initial_state.get("discovered_knowledge_ids", []):
		if not knowledge_ids.has(str(knowledge_id_value)):
			errors.append("initial_state.discovered_knowledge_ids が未知のknowledge `%s`を参照しています。" % knowledge_id_value)

	for state_value in scenario["state_definitions"]:
		if typeof(state_value) != TYPE_DICTIONARY:
			continue
		var state := state_value as Dictionary
		if str(state.get("type", "")) != "bool":
			errors.append("state `%s` のtypeは現在boolだけを使用できます。" % state.get("id", ""))
		if not (state.get("initial_value", null) is bool):
			errors.append("state `%s` のinitial_valueはboolである必要があります。" % state.get("id", ""))
		if str(state.get("mutation", "")) not in ["monotonic", "mutable"]:
			errors.append("state `%s` のmutationが不正です。" % state.get("id", ""))
		if str(state.get("owner", "")) not in ["ai_proposed", "system"]:
			errors.append("state `%s` のownerが不正です。" % state.get("id", ""))

	var location_rows := _rows_by_id(scenario["locations"])
	for location_value in scenario["locations"]:
		if typeof(location_value) != TYPE_DICTIONARY:
			continue
		var location := location_value as Dictionary
		var access := location.get("initial_access", {}) as Dictionary
		var known := bool(access.get("known", false))
		var route_known := bool(access.get("route_known", false))
		var unlocked := bool(access.get("unlocked", false))
		if route_known and not known:
			errors.append("location `%s` はknown=falseのままroute_known=trueにできません。" % location.get("id", ""))
		if unlocked and not route_known:
			errors.append("location `%s` はroute_known=falseのままunlocked=trueにできません。" % location.get("id", ""))
		for connected_id_value in location.get("connected_location_ids", []):
			var connected_id := str(connected_id_value)
			if not location_ids.has(connected_id):
				errors.append("location `%s` が未知の接続先 `%s` を参照しています。" % [location.get("id", ""), connected_id])
			elif not (location_rows[connected_id] as Dictionary).get("connected_location_ids", []).has(str(location.get("id", ""))):
				errors.append("location接続 `%s` <-> `%s` が双方向定義ではありません。" % [location.get("id", ""), connected_id])

	for character_value in scenario["core_characters"]:
		if typeof(character_value) != TYPE_DICTIONARY:
			continue
		var character := character_value as Dictionary
		for location_id in character.get("available_location_ids", []):
			if not location_ids.has(str(location_id)):
				errors.append("character `%s` が未知の場所 `%s` を参照しています。" % [character.get("id", ""), location_id])
		for knowledge_key in ["knowledge_ids", "secret_knowledge_ids"]:
			if not (character.get(knowledge_key, []) is Array):
				errors.append("character `%s` の%sはArrayである必要があります。" % [character.get("id", ""), knowledge_key])
				continue
			for knowledge_id_value in character.get(knowledge_key, []):
				if not knowledge_ids.has(str(knowledge_id_value)):
					errors.append("character `%s` が未知のknowledge `%s` を参照しています。" % [character.get("id", ""), knowledge_id_value])
		for required_character_list in ["root_motives", "behavior_rules"]:
			if not (character.get(required_character_list, []) is Array) or (character.get(required_character_list, []) as Array).is_empty():
				errors.append("character `%s` の%sには1件以上の固定設定が必要です。" % [character.get("id", ""), required_character_list])
		var character_knowledge: Array = character.get("knowledge_ids", [])
		for secret_id_value in character.get("secret_knowledge_ids", []):
			if not character_knowledge.has(secret_id_value):
				errors.append("character `%s` のsecret knowledge `%s` はknowledge_idsにも含めてください。" % [character.get("id", ""), secret_id_value])
		var initial_character_state: Variant = character.get("initial_character_state", {})
		if not (initial_character_state is Dictionary):
			errors.append("character `%s`.initial_character_state はDictionaryである必要があります。" % character.get("id", ""))
		else:
			var character_state := initial_character_state as Dictionary
			if int(character_state.get("trust", -99)) < -3 or int(character_state.get("trust", 99)) > 3:
				errors.append("character `%s` のtrustは-3から3で指定してください。" % character.get("id", ""))
			if int(character_state.get("fear", -99)) < 0 or int(character_state.get("fear", 99)) > 3:
				errors.append("character `%s` のfearは0から3で指定してください。" % character.get("id", ""))
			if int(character_state.get("cooperation", -99)) < -3 or int(character_state.get("cooperation", 99)) > 3:
				errors.append("character `%s` のcooperationは-3から3で指定してください。" % character.get("id", ""))

	# ----------------------------------------------------------
	# 変更不可の知識台帳を検証します。
	# core=trueの情報は動的な場所・人物・噂から新規取得できないため、
	# dynamic_sources_allowed=trueを設定したシナリオは開始前に拒否します。
	# ----------------------------------------------------------
	for knowledge_value in scenario["knowledge_entries"]:
		if typeof(knowledge_value) != TYPE_DICTIONARY:
			continue
		var knowledge := knowledge_value as Dictionary
		var knowledge_id := str(knowledge.get("id", ""))
		if str(knowledge.get("category", "")) not in ["fact", "testimony", "rumor", "hypothesis", "secret"]:
			errors.append("knowledge `%s` のcategoryが不正です。" % knowledge_id)
		if str(knowledge.get("certainty", "")) not in ["confirmed", "incomplete", "subjective"]:
			errors.append("knowledge `%s` のcertaintyが不正です。" % knowledge_id)
		if str(knowledge.get("content", "")).strip_edges().is_empty():
			errors.append("knowledge `%s` のcontentが空です。" % knowledge_id)
		if bool(knowledge.get("core", false)) and bool(knowledge.get("dynamic_sources_allowed", false)):
			errors.append("core knowledge `%s` は動的生成元から取得可能にできません。" % knowledge_id)
		for state_id_value in knowledge.get("required_state_ids", []):
			if not state_ids.has(str(state_id_value)):
				errors.append("knowledge `%s` が未知のstate `%s` を参照しています。" % [knowledge_id, state_id_value])
		for character_id_value in knowledge.get("source_character_ids", []):
			if not character_ids.has(str(character_id_value)):
				errors.append("knowledge `%s` が未知のcharacter `%s` を参照しています。" % [knowledge_id, character_id_value])
		for location_id_value in knowledge.get("source_location_ids", []):
			if not location_ids.has(str(location_id_value)):
				errors.append("knowledge `%s` が未知のlocation `%s` を参照しています。" % [knowledge_id, location_id_value])
		for action_id_value in knowledge.get("discover_via_intent_ids", []):
			if not action_ids.has(str(action_id_value)):
				errors.append("knowledge `%s` が未知のaction_intent `%s` を参照しています。" % [knowledge_id, action_id_value])

	for action_value in scenario["action_intents"]:
		if typeof(action_value) != TYPE_DICTIONARY:
			continue
		var action := action_value as Dictionary
		for mode_value in action.get("allowed_modes", []):
			if not ACTION_MODES.has(str(mode_value)):
				errors.append("action `%s` のallowed_mode `%s` が不正です。" % [action.get("id", ""), mode_value])
		for location_id_value in action.get("required_location_ids", []):
			if not location_ids.has(str(location_id_value)):
				errors.append("action `%s` が未知の場所 `%s` を参照しています。" % [action.get("id", ""), location_id_value])
		for character_id_value in action.get("required_character_ids", []):
			if not character_ids.has(str(character_id_value)):
				errors.append("action `%s` が未知の人物 `%s` を参照しています。" % [action.get("id", ""), character_id_value])
		for state_key in ["required_state_ids", "state_updates"]:
			for state_id_value in action.get(state_key, []):
				if not state_ids.has(str(state_id_value)):
					errors.append("action `%s` が未知のstate `%s` を参照しています。" % [action.get("id", ""), state_id_value])
		var system_updates: Variant = action.get("system_state_updates", {})
		if typeof(system_updates) == TYPE_DICTIONARY:
			for state_id_value in (system_updates as Dictionary).keys():
				if not state_ids.has(str(state_id_value)):
					errors.append("action `%s` が未知のsystem state `%s` を参照しています。" % [action.get("id", ""), state_id_value])
		for item_key in ["required_item_ids", "inventory_add_item_ids", "inventory_remove_item_ids", "consume_item_ids"]:
			for item_id_value in action.get(item_key, []):
				if not item_ids.has(str(item_id_value)):
					errors.append("action `%s` が未知のitem `%s` を参照しています。" % [action.get("id", ""), item_id_value])
		for object_id_value in action.get("target_object_ids", []):
			if not story_object_ids.has(str(object_id_value)):
				errors.append("action `%s` が未知のstory_object `%s` を参照しています。" % [action.get("id", ""), object_id_value])
		for knowledge_id_value in action.get("reveal_knowledge_ids", []):
			if not knowledge_ids.has(str(knowledge_id_value)):
				errors.append("action `%s` が未知のknowledge `%s` を公開しようとしています。" % [action.get("id", ""), knowledge_id_value])

	for object_value in scenario.get("story_objects", []):
		if typeof(object_value) != TYPE_DICTIONARY:
			continue
		var story_object := object_value as Dictionary
		if not location_ids.has(str(story_object.get("location_id", ""))):
			errors.append("story_object `%s` が未知の場所 `%s` を参照しています。" % [story_object.get("id", ""), story_object.get("location_id", "")])
		for state_key in ["required_state_ids", "result_state_ids"]:
			for state_id_value in story_object.get(state_key, []):
				if not state_ids.has(str(state_id_value)):
					errors.append("story_object `%s` が未知のstate `%s` を参照しています。" % [story_object.get("id", ""), state_id_value])

	for link_value in scenario.get("state_item_links", []):
		if typeof(link_value) != TYPE_DICTIONARY:
			errors.append("state_item_linksの各要素はDictionaryである必要があります。")
			continue
		var link := link_value as Dictionary
		if not state_ids.has(str(link.get("state_id", ""))):
			errors.append("state_item_linkが未知のstate `%s` を参照しています。" % link.get("state_id", ""))
		if not item_ids.has(str(link.get("item_id", ""))):
			errors.append("state_item_linkが未知のitem `%s` を参照しています。" % link.get("item_id", ""))
		if str(link.get("sync_mode", "grant_once")) not in ["grant_once", "possession"]:
			errors.append("state_item_linkのsync_modeが不正です。")

	for clue_value in scenario.get("clues", []):
		if typeof(clue_value) != TYPE_DICTIONARY:
			continue
		var clue := clue_value as Dictionary
		for state_id_value in clue.get("result_state_ids", []):
			if not state_ids.has(str(state_id_value)):
				errors.append("clue `%s` が未知のstate `%s`を参照しています。" % [clue.get("id", ""), state_id_value])

	for beat_value in scenario.get("story_beats", []):
		if typeof(beat_value) != TYPE_DICTIONARY:
			continue
		var beat := beat_value as Dictionary
		for state_id_value in beat.get("completion_state_ids", []):
			if not state_ids.has(str(state_id_value)):
				errors.append("story_beat `%s` が未知のstate `%s`を参照しています。" % [beat.get("id", ""), state_id_value])

	# ----------------------------------------------------------
	# 会話導線は画面へ選択肢として出さず、現在の人物へ渡す資料です。
	# 人物・場所・進行条件の参照切れがあると誤ったNPCが未知情報を案内するため、
	# ゲーム開始前にシナリオ原本の整合性を検証します。
	# ----------------------------------------------------------
	for guidance_value in scenario.get("guidance_rules", []):
		if typeof(guidance_value) != TYPE_DICTIONARY:
			errors.append("guidance_rulesの各要素はDictionaryである必要があります。")
			continue
		var guidance := guidance_value as Dictionary
		var guidance_id := str(guidance.get("id", ""))
		var guidance_character_id := str(guidance.get("character_id", ""))
		if not character_ids.has(guidance_character_id):
			errors.append("guidance_rule `%s` が未知のcharacter `%s`を参照しています。" % [guidance_id, guidance_character_id])
		var guidance_location_id := str(guidance.get("required_location_id", ""))
		if not guidance_location_id.is_empty() and not location_ids.has(guidance_location_id):
			errors.append("guidance_rule `%s` が未知の現在地 `%s`を参照しています。" % [guidance_id, guidance_location_id])
		var related_location_id := str(guidance.get("related_location_id", ""))
		if not related_location_id.is_empty() and not location_ids.has(related_location_id):
			errors.append("guidance_rule `%s` が未知の案内先 `%s`を参照しています。" % [guidance_id, related_location_id])
		_validate_state_condition_references(guidance.get("when", {}), state_ids, "guidance_rule `%s`.when" % guidance_id, errors)
		for forbidden_state_id_value in guidance.get("forbidden_state_ids", []):
			if not state_ids.has(str(forbidden_state_id_value)):
				errors.append("guidance_rule `%s` が未知の禁止state `%s`を参照しています。" % [guidance_id, forbidden_state_id_value])

	for reveal_rule_value in scenario.get("secret_reveal_rules", []):
		if typeof(reveal_rule_value) != TYPE_DICTIONARY:
			errors.append("secret_reveal_rulesの各要素はDictionaryである必要があります。")
			continue
		var reveal_rule := reveal_rule_value as Dictionary
		for state_id_value in reveal_rule.get("required_state_ids", []):
			if not state_ids.has(str(state_id_value)):
				errors.append("secret_reveal_rule `%s` が未知のstate `%s`を参照しています。" % [reveal_rule.get("id", ""), state_id_value])
		for speaker_id_value in reveal_rule.get("allowed_speaker_ids", []):
			var speaker_id := str(speaker_id_value)
			if speaker_id not in ["narrator", "AI相談"] and not character_ids.has(speaker_id):
				errors.append("secret_reveal_rule `%s` が未知のspeaker `%s`を参照しています。" % [reveal_rule.get("id", ""), speaker_id])

	for ending_value in scenario["endings"]:
		if typeof(ending_value) != TYPE_DICTIONARY:
			continue
		var ending := ending_value as Dictionary
		var requirements := ending.get("hard_requirements", {}) as Dictionary
		for state_id in requirements.get("required_state_ids", []):
			if not state_ids.has(str(state_id)):
				errors.append("ending `%s` が未知のstate `%s`を参照しています。" % [ending.get("id", ""), state_id])
		for state_id in requirements.get("forbidden_state_ids", []):
			if not state_ids.has(str(state_id)):
				errors.append("ending `%s` が未知の禁止state `%s`を参照しています。" % [ending.get("id", ""), state_id])
		for item_id in requirements.get("required_item_ids", []):
			if not item_ids.has(str(item_id)):
				errors.append("ending `%s` が未知のitem `%s`を参照しています。" % [ending.get("id", ""), item_id])
		var required_location_id := str(requirements.get("required_location_id", ""))
		if not required_location_id.is_empty() and not location_ids.has(required_location_id):
			errors.append("ending `%s` が未知の場所 `%s`を参照しています。" % [ending.get("id", ""), required_location_id])
		for action_id in requirements.get("required_action_intent_ids", []):
			if not action_ids.has(str(action_id)):
				errors.append("ending `%s` が未知のaction_intent `%s`を参照しています。" % [ending.get("id", ""), action_id])
		var ending_state_updates: Variant = ending.get("system_state_updates", {})
		if ending_state_updates is Dictionary:
			for state_id_value in (ending_state_updates as Dictionary).keys():
				var state_id := str(state_id_value)
				if not state_ids.has(state_id):
					errors.append("ending `%s` が未知の更新state `%s`を参照しています。" % [ending.get("id", ""), state_id])
					continue
				var state_definition := _find_row_by_id(scenario["state_definitions"], state_id)
				if str(state_definition.get("owner", "")) != "system":
					errors.append("ending `%s` はAI所有state `%s`を直接更新できません。" % [ending.get("id", ""), state_id])
		if str(ending.get("trigger_mode", "")) not in ["action", "system_only"]:
			errors.append("ending `%s` のtrigger_modeが不正です。" % ending.get("id", ""))

	for access_rule_value in scenario.get("location_access_rules", []):
		if typeof(access_rule_value) != TYPE_DICTIONARY:
			continue
		var access_rule := access_rule_value as Dictionary
		if not location_ids.has(str(access_rule.get("location_id", ""))):
			errors.append("location_access_ruleが未知の場所 `%s` を参照しています。" % access_rule.get("location_id", ""))
		for condition_name in ["known_when", "route_known_when", "unlocked_when"]:
			_validate_state_condition_references(access_rule.get(condition_name, {}), state_ids, "location_access_rule.%s" % condition_name, errors)
		for state_id in access_rule.get("on_entry_state_ids", []):
			if not state_ids.has(str(state_id)):
				errors.append("location_access_ruleが未知の入場state `%s` を参照しています。" % state_id)
		var unsafe_entry: Variant = access_rule.get("unsafe_entry", {})
		if unsafe_entry is Dictionary:
			var unsafe_ending_id := str((unsafe_entry as Dictionary).get("ending_id", ""))
			if not unsafe_ending_id.is_empty() and not ending_ids.has(unsafe_ending_id):
				errors.append("unsafe_entryが未知のending `%s`を参照しています。" % unsafe_ending_id)

	var dynamic_policy: Variant = scenario.get("dynamic_entity_policy", {})
	if not (dynamic_policy is Dictionary):
		errors.append("dynamic_entity_policy はDictionaryである必要があります。")
	else:
		var policy := dynamic_policy as Dictionary
		for count_key in ["maximum_active_characters", "maximum_recurring_characters"]:
			if int(policy.get(count_key, 0)) < 0:
				errors.append("dynamic_entity_policy.%s は0以上である必要があります。" % count_key)
		for list_key in ["allowed_roles", "forbidden_roles", "forbidden_contradictions"]:
			if not (policy.get(list_key, []) is Array):
				errors.append("dynamic_entity_policy.%s はArrayである必要があります。" % list_key)

	var generation_policy := scenario.get("generation_policy", {}) as Dictionary
	var immutable_sections: Variant = generation_policy.get("immutable_sections", [])
	if not (immutable_sections is Array):
		errors.append("generation_policy.immutable_sections はArrayである必要があります。")
	else:
		for required_section in ["truth", "knowledge_entries", "core_characters", "items", "endings"]:
			if not (immutable_sections as Array).has(required_section):
				errors.append("generation_policy.immutable_sections に `%s` が必要です。" % required_section)
	var dynamic_events := generation_policy.get("dynamic_events", {}) as Dictionary
	if bool(dynamic_events.get("enabled", false)):
		errors.append("現在の形式では動的サイドイベントを有効にできません。")
	var dynamic_rumors := generation_policy.get("dynamic_rumors", {}) as Dictionary
	if bool(dynamic_rumors.get("allow_false_information", true)):
		errors.append("動的な偽情報は許可できません。")
	if not bool(dynamic_rumors.get("must_reference_knowledge_id", false)):
		errors.append("動的な噂は固定knowledge IDへの参照が必須です。")
	var dynamic_locations := generation_policy.get("dynamic_locations", {}) as Dictionary
	if bool(dynamic_locations.get("can_reveal_core_knowledge", true)):
		errors.append("動的場所からcore knowledgeを取得可能にできません。")
	if bool(dynamic_locations.get("can_contain_key_items", true)):
		errors.append("動的場所にキーアイテムを配置できません。")

	return errors


static func _validate_with_schema_document(scenario: Dictionary) -> Array:
	var errors: Array = []
	if not FileAccess.file_exists(SCHEMA_DOCUMENT_PATH):
		return ["シナリオスキーマがありません: %s" % SCHEMA_DOCUMENT_PATH]
	var file := FileAccess.open(SCHEMA_DOCUMENT_PATH, FileAccess.READ)
	if file == null:
		return ["シナリオスキーマを開けません。"]
	var schema_value: Variant = JSON.parse_string(file.get_as_text())
	if not (schema_value is Dictionary):
		return ["シナリオスキーマJSONが不正です。"]
	_validate_schema_node(scenario, schema_value as Dictionary, schema_value as Dictionary, "$", errors)
	return errors


static func _validate_schema_node(
	value: Variant,
	schema: Dictionary,
	root_schema: Dictionary,
	path: String,
	errors: Array
) -> void:
	# ----------------------------------------------------------
	# 本プロジェクトのscenario_schema.jsonで使用する主要キーワードだけを実装します。
	# type / required / properties / items / minItems / minimum / minLength / $ref を扱います。
	# ----------------------------------------------------------

	if schema.has("$ref"):
		var resolved := _resolve_schema_reference(root_schema, str(schema["$ref"]))
		if resolved.is_empty():
			errors.append("%s のスキーマ参照を解決できません。" % path)
			return
		_validate_schema_node(value, resolved, root_schema, path, errors)
		return

	var expected_type := str(schema.get("type", ""))
	if not expected_type.is_empty() and not _matches_schema_type(value, expected_type):
		errors.append("%s は%sである必要があります。" % [path, expected_type])
		return

	if expected_type == "object":
		var object_value := value as Dictionary
		for required_value in schema.get("required", []):
			var required_name := str(required_value)
			if not object_value.has(required_name):
				errors.append("%s.%s は必須です。" % [path, required_name])
		var properties := schema.get("properties", {}) as Dictionary
		for property_name_value in properties.keys():
			var property_name := str(property_name_value)
			if object_value.has(property_name) and typeof(properties[property_name]) == TYPE_DICTIONARY:
				_validate_schema_node(object_value[property_name], properties[property_name] as Dictionary, root_schema, "%s.%s" % [path, property_name], errors)
	elif expected_type == "array":
		var array_value := value as Array
		if array_value.size() < int(schema.get("minItems", 0)):
			errors.append("%s の要素数が不足しています。" % path)
		var item_schema: Variant = schema.get("items", {})
		if item_schema is Dictionary:
			for index in range(array_value.size()):
				_validate_schema_node(array_value[index], item_schema as Dictionary, root_schema, "%s[%s]" % [path, index], errors)
	elif expected_type == "string" and (value as String).length() < int(schema.get("minLength", 0)):
		errors.append("%s が短すぎます。" % path)
	elif expected_type == "integer" and int(value) < int(schema.get("minimum", -2147483648)):
		errors.append("%s が最小値を下回っています。" % path)


static func _resolve_schema_reference(root_schema: Dictionary, reference: String) -> Dictionary:
	if not reference.begins_with("#/"):
		return {}
	var current: Variant = root_schema
	for part in reference.trim_prefix("#/").split("/"):
		if not (current is Dictionary) or not (current as Dictionary).has(part):
			return {}
		current = (current as Dictionary)[part]
	return current as Dictionary if current is Dictionary else {}


static func _matches_schema_type(value: Variant, expected_type: String) -> bool:
	match expected_type:
		"object":
			return value is Dictionary
		"array":
			return value is Array
		"string":
			return value is String
		"integer":
			# GodotのJSONパーサーは2のような整数表記もfloat 2.0で返す場合があります。
			return value is int or (value is float and is_equal_approx(value as float, float(int(value))))
		"number":
			return value is int or value is float
		"boolean":
			return value is bool
	return true


static func _validate_state_condition_references(
	condition_value: Variant,
	state_ids: Dictionary,
	label: String,
	errors: Array
) -> void:
	if not (condition_value is Dictionary):
		errors.append("%s はDictionaryである必要があります。" % label)
		return
	var condition := condition_value as Dictionary
	for state_id_value in condition.get("all_state_ids", []):
		if not state_ids.has(str(state_id_value)):
			errors.append("%s が未知のstate `%s`を参照しています。" % [label, state_id_value])
	for group_value in condition.get("any_all_state_ids", []):
		if not (group_value is Array):
			errors.append("%s.any_all_state_ids の各要素はArrayである必要があります。" % label)
			continue
		for state_id_value in group_value:
			if not state_ids.has(str(state_id_value)):
				errors.append("%s が未知のstate `%s`を参照しています。" % [label, state_id_value])


static func _rows_by_id(rows: Array) -> Dictionary:
	var result := {}
	for row_value in rows:
		if typeof(row_value) == TYPE_DICTIONARY:
			var row := row_value as Dictionary
			result[str(row.get("id", ""))] = row
	return result


static func _find_row_by_id(rows: Array, target_id: String) -> Dictionary:
	# エンディング効果など、単発のID参照先を検証するための小さな検索関数です。
	for row_value in rows:
		if typeof(row_value) == TYPE_DICTIONARY and str((row_value as Dictionary).get("id", "")) == target_id:
			return row_value as Dictionary
	return {}


static func _collect_unique_ids(rows: Array, section_name: String, errors: Array) -> Dictionary:
	# ----------------------------------------------------------
	# 配列内のIDを集合化します。
	# 空IDや重複IDは、セーブ復元時に別データを上書きするため拒否します。
	# ----------------------------------------------------------

	var ids := {}
	for row_value in rows:
		if typeof(row_value) != TYPE_DICTIONARY:
			errors.append("%s にDictionary以外の要素があります。" % section_name)
			continue
		var row := row_value as Dictionary
		var id := str(row.get("id", "")).strip_edges()
		if id.is_empty():
			errors.append("%s に空のidがあります。" % section_name)
			continue
		if ids.has(id):
			errors.append("%s でid `%s` が重複しています。" % [section_name, id])
			continue
		ids[id] = true
	return ids


static func _result(ok: bool, data: Dictionary, errors: Array) -> Dictionary:
	return {
		"ok": ok,
		"data": data,
		"errors": errors
	}
