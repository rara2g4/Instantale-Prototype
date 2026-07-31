extends RefCounted
class_name ContextSelector


# ==========================================================
# AI送信用コンテキスト選択
# 全シナリオを毎回送らず、現在地・会話相手・入力語・関連IDから必要情報を選びます。
# ==========================================================


const MAX_RELEVANT_ENTITIES := 16
const MAX_RELEVANT_ENTITY_CHARS := 16000
const MAX_CONTEXT_INDEX_ROWS := 200
const RECENT_TRANSCRIPT_COUNT := 12
const RECENT_MEMORY_COUNT := 8
const RELEVANT_MEMORY_COUNT := 12
const MAX_CONTEXT_REQUEST_IDS := 12
const MAX_CONTEXT_REQUEST_ID_CHARS := 64


static func build_public_decision_context(
	scenario: Dictionary,
	session_snapshot: Dictionary,
	transcript_rows: Array,
	action_mode: String,
	user_text: String
) -> Dictionary:
	# ----------------------------------------------------------
	# 新しい進行判断AIへ渡す「公開済み情報だけ」のコンテキストです。
	#
	# 重要:
	# - falseの全フラグ一覧を送らない
	# - 未認知の場所を送らない
	# - 現在実行できない行動IDや結末IDを送らない
	# - AIにフラグ値を直接書かせず、effect_idだけを選ばせる
	#
	# これにより、AIが先の展開を知ったうえで台詞を作る問題を入口で防ぎます。
	# ----------------------------------------------------------

	var current_location_id := str(session_snapshot.get("current_location_id", ""))
	var selected_character_id := str(session_snapshot.get("selected_character_id", ""))
	var current_location := _find_row_by_id(scenario.get("locations", []), current_location_id)
	var selected_character := _find_row_by_id(scenario.get("core_characters", []), selected_character_id)
	var dynamic_world := session_snapshot.get("dynamic_world", {}) as Dictionary
	if current_location.is_empty():
		current_location = _find_row_by_id(dynamic_world.get("locations", []), current_location_id)
	if selected_character.is_empty():
		selected_character = _find_row_by_id(dynamic_world.get("characters", []), selected_character_id)
	var available_intents := _select_available_action_intents(scenario, session_snapshot, action_mode)
	var available_knowledge := _select_available_knowledge(
		scenario,
		session_snapshot,
		available_intents,
		user_text
	)
	var eligible_endings := _select_endings(scenario, session_snapshot, user_text.to_lower())
	var structured_memory: Variant = session_snapshot.get("memory_events", [])
	if not (structured_memory is Array) or (structured_memory as Array).is_empty():
		structured_memory = session_snapshot.get("memory_log", [])

	return {
		"scenario": _pick_fields(
			scenario.get("scenario", {}),
			["id", "title", "genre", "central_problem"]
		),
		"action_mode": "act" if action_mode == "inspect" else action_mode,
		"player_input": user_text,
		"current_scene": _pick_fields(
			current_location,
			["id", "name", "description", "visible_features", "atmosphere", "aliases"]
		),
		"selected_character": _pick_fields(
			selected_character,
			["id", "name", "role", "profile", "public_goals", "behavior_rules"]
		) if not selected_character.is_empty() else {},
		"selected_character_state": _selected_character_state(session_snapshot, selected_character_id),
		"confirmed_facts": _build_confirmed_facts(scenario, session_snapshot),
		"known_knowledge": _select_discovered_knowledge(scenario, session_snapshot),
		"available_knowledge": available_knowledge,
		"inventory": session_snapshot.get("inventory", []),
		"available_moves": _select_available_moves(scenario, session_snapshot),
		"scene_affordances": _select_scene_affordances(current_location),
		"available_action_intents": available_intents,
		"active_guidance": _select_active_guidance(scenario, session_snapshot, action_mode),
		"generation_policy": _public_generation_policy(scenario),
		"eligible_endings": eligible_endings,
		"relevant_memory": _select_memory(structured_memory, user_text),
		"recent_transcript": _take_last(transcript_rows, RECENT_TRANSCRIPT_COUNT)
	}


static func _select_available_knowledge(
	scenario: Dictionary,
	snapshot: Dictionary,
	available_intents: Array,
	user_text: String
) -> Array:
	# ----------------------------------------------------------
	# AIが今回の返答で使える知識だけを選びます。
	# 変更不可の本文はscenarioから取り、セーブ側にはIDだけを保持します。
	# 人物関係値が低くてもcore情報を永久には隠さず、提示方法だけを変えます。
	# ----------------------------------------------------------

	var result: Array = []
	var scored: Array = []
	var discovered: Array = snapshot.get("discovered_knowledge_ids", [])
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var selected_character_id := str(snapshot.get("selected_character_id", ""))
	var state_values := snapshot.get("flags", {}) as Dictionary
	var available_intent_ids: Array = []
	for intent_value in available_intents:
		if intent_value is Dictionary:
			available_intent_ids.append(str((intent_value as Dictionary).get("id", "")))
	var lowered_input := user_text.to_lower()

	for knowledge_value in scenario.get("knowledge_entries", []):
		if not (knowledge_value is Dictionary):
			continue
		var knowledge := knowledge_value as Dictionary
		var knowledge_id := str(knowledge.get("id", ""))
		var prerequisites_met := true
		for state_id_value in knowledge.get("required_state_ids", []):
			if not bool(state_values.get(str(state_id_value), false)):
				prerequisites_met = false
				break
		if not prerequisites_met:
			continue

		var is_discovered := discovered.has(knowledge_id)
		var fixed_character_source := (knowledge.get("source_character_ids", []) as Array).has(selected_character_id)
		var fixed_location_source := (knowledge.get("source_location_ids", []) as Array).has(current_location_id)
		var intent_source := false
		for intent_id_value in knowledge.get("discover_via_intent_ids", []):
			if available_intent_ids.has(str(intent_id_value)):
				intent_source = true
				break
		if not is_discovered and not bool(knowledge.get("initially_known", false)) \
				and not fixed_character_source and not fixed_location_source and not intent_source:
			continue

		var score := 10
		if is_discovered:
			score += 30
		if fixed_character_source:
			score += 25
		if fixed_location_source or intent_source:
			score += 20
		if _input_mentions_entity(lowered_input, knowledge):
			score += 80
		for topic_value in knowledge.get("topics", []):
			var topic := str(topic_value).to_lower()
			if not topic.is_empty() and lowered_input.contains(topic):
				score += 35
		var public_row := _public_knowledge_row(knowledge)
		public_row["is_discovered"] = is_discovered
		public_row["allowed_intent_ids"] = knowledge.get("discover_via_intent_ids", []).duplicate()
		scored.append({"score": score, "row": public_row})

	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("score", 0)) > int(b.get("score", 0))
	)
	for scored_value in scored.slice(0, 12):
		result.append((scored_value as Dictionary).get("row", {}))
	return result


static func _select_discovered_knowledge(scenario: Dictionary, snapshot: Dictionary) -> Array:
	var result: Array = []
	var discovered: Array = snapshot.get("discovered_knowledge_ids", [])
	for knowledge_value in scenario.get("knowledge_entries", []):
		if knowledge_value is Dictionary:
			var knowledge := knowledge_value as Dictionary
			if discovered.has(str(knowledge.get("id", ""))):
				result.append(_public_knowledge_row(knowledge))
	return result.slice(maxi(result.size() - 16, 0))


static func _public_knowledge_row(knowledge: Dictionary) -> Dictionary:
	return _pick_fields(
		knowledge,
		["id", "name", "category", "content", "certainty", "topics", "aliases", "core"]
	)


static func _selected_character_state(snapshot: Dictionary, character_id: String) -> Dictionary:
	if character_id.is_empty():
		return {}
	var states := snapshot.get("character_states", {}) as Dictionary
	var state_value: Variant = states.get(character_id, {})
	return (state_value as Dictionary).duplicate(true) if state_value is Dictionary else {}


static func _public_generation_policy(scenario: Dictionary) -> Dictionary:
	var policy := scenario.get("generation_policy", {}) as Dictionary
	return _pick_fields(
		policy,
		["dynamic_characters", "dynamic_locations", "dynamic_rumors", "dynamic_events", "relationship_model"]
	)


static func build_context(
	scenario: Dictionary,
	session_snapshot: Dictionary,
	transcript_rows: Array,
	action_mode: String,
	user_text: String,
	requested_ids: Array = []
) -> Dictionary:
	# ----------------------------------------------------------
	# 1. 全エンティティを小さな索引へまとめる
	# 2. 現在地などを起点に点数を付ける
	# 3. 関連IDを1段階だけ展開する
	# 4. 文字数上限内で詳細を選ぶ
	# という順番でAI用資料を作ります。
	# ----------------------------------------------------------

	var entities := _collect_entities(
		scenario,
		session_snapshot.get("dynamic_world", {}),
		session_snapshot.get("flags", {}) as Dictionary
	)
	var entity_by_id := {}
	for entity_value in entities:
		var entity := entity_value as Dictionary
		var entity_id := str(entity.get("id", ""))
		# 固定シナリオを先に収集するため、同一IDの動的データでは上書きしません。
		if not entity_id.is_empty() and not entity_by_id.has(entity_id):
			entity_by_id[entity_id] = entity

	var scores := {}
	_add_score(scores, str(session_snapshot.get("current_location_id", "")), 100)
	_add_score(scores, str(session_snapshot.get("selected_character_id", "")), 100)
	_add_score(scores, str(session_snapshot.get("active_story_arc_id", "")), 60)

	# 現在地にある固定物体は、プレイヤーがまだ名前を知らなくても探索候補です。
	# 前提状態を満たす物体だけを関連資料へ入れ、未発見物の名前当てを不要にします。
	var current_location_id := str(session_snapshot.get("current_location_id", ""))
	var state_values := session_snapshot.get("flags", {}) as Dictionary
	for object_value in scenario.get("story_objects", []):
		if typeof(object_value) != TYPE_DICTIONARY:
			continue
		var story_object := object_value as Dictionary
		if str(story_object.get("location_id", "")) != current_location_id:
			continue
		var prerequisites_met := true
		for state_id_value in story_object.get("required_state_ids", []):
			if not bool(state_values.get(str(state_id_value), false)):
				prerequisites_met = false
				break
		if prerequisites_met:
			_add_score(scores, str(story_object.get("id", "")), 70)

	var lowered_input := user_text.to_lower()
	for entity_id in entity_by_id.keys():
		var entity := entity_by_id[entity_id] as Dictionary
		if _input_mentions_entity(lowered_input, entity):
			_add_score(scores, str(entity_id), 80)
		for tag in entity.get("tags", []):
			var tag_text := str(tag).to_lower()
			if not tag_text.is_empty() and lowered_input.contains(tag_text):
				_add_score(scores, str(entity_id), 25)

	for requested_id in requested_ids:
		_add_score(scores, str(requested_id), 1000)

	var seed_ids := scores.keys().duplicate()
	for seed_id in seed_ids:
		if not entity_by_id.has(seed_id):
			continue
		var seed := entity_by_id[seed_id] as Dictionary
		for related_id in seed.get("related_ids", []):
			_add_score(scores, str(related_id), 35)

	var ranked_ids := scores.keys()
	ranked_ids.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int(scores.get(a, 0)) > int(scores.get(b, 0))
	)

	var relevant_entities: Array = []
	var used_chars := 0
	for entity_id in ranked_ids:
		if relevant_entities.size() >= MAX_RELEVANT_ENTITIES:
			break
		if not entity_by_id.has(entity_id):
			continue
		var entity := (entity_by_id[entity_id] as Dictionary).duplicate(true)
		entity["context_score"] = int(scores.get(entity_id, 0))
		var serialized := JSON.stringify(entity)
		if not relevant_entities.is_empty() and used_chars + serialized.length() > MAX_RELEVANT_ENTITY_CHARS:
			break
		relevant_entities.append(entity)
		used_chars += serialized.length()

	return {
		"scenario_core": _build_bounded_scenario_core(scenario),
		"director_policy": scenario.get("director_policy", {}),
		"dynamic_entity_policy": scenario.get("dynamic_entity_policy", {}),
		"location_access_rules": _select_access_rules(scenario, session_snapshot, lowered_input),
		"contract_ids": {
			"state_ids": _collect_ids(scenario.get("state_definitions", [])),
			"system_owned_state_ids": _collect_system_owned_state_ids(scenario.get("state_definitions", [])),
			"location_ids": _collect_ids(scenario.get("locations", [])),
			"character_ids": _collect_ids(scenario.get("core_characters", [])),
			"action_intent_ids": _collect_ids(scenario.get("action_intents", [])),
			"ending_ids": _collect_ids(scenario.get("endings", []))
		},
		"action_mode": action_mode,
		"player_input": user_text,
		"current_state": _build_current_state(session_snapshot),
		"available_action_intents": _select_available_action_intents(scenario, session_snapshot, action_mode),
		"active_guidance": _select_active_guidance(scenario, session_snapshot, action_mode),
		"relevant_entities": relevant_entities,
		"relevant_endings": _select_endings(scenario, session_snapshot, lowered_input),
		"recent_memory": _select_memory(session_snapshot.get("memory_log", []), user_text),
		"recent_transcript": _take_last(transcript_rows, RECENT_TRANSCRIPT_COUNT),
		"available_context_index": _build_compact_index(entities)
	}


static func validate_context_request(payload: Dictionary, context_packet: Dictionary) -> Dictionary:
	# ----------------------------------------------------------
	# AIが要求できるIDを、今回提示した索引内の最大12件に限定します。
	# 未知IDで無駄な2回目通信が発生することを防ぎます。
	# ----------------------------------------------------------

	var request_value: Variant = payload.get("context_request", {})
	if typeof(request_value) != TYPE_DICTIONARY:
		return {"ok": false, "ids": [], "error": "context_request はDictionaryである必要があります。"}
	var ids_value: Variant = (request_value as Dictionary).get("required_ids", [])
	if not (ids_value is Array):
		return {"ok": false, "ids": [], "error": "context_request.required_ids はArrayである必要があります。"}
	if (ids_value as Array).size() > MAX_CONTEXT_REQUEST_IDS:
		return {"ok": false, "ids": [], "error": "追加情報要求は%s件までです。" % MAX_CONTEXT_REQUEST_IDS}
	var allowed_ids := {}
	for index_value in context_packet.get("available_context_index", []):
		if typeof(index_value) == TYPE_DICTIONARY:
			allowed_ids[str((index_value as Dictionary).get("id", ""))] = true
	var result: Array = []
	for id_value in ids_value:
		if not (id_value is String):
			return {"ok": false, "ids": [], "error": "追加情報IDは文字列である必要があります。"}
		var id := (id_value as String).strip_edges()
		if id.length() > MAX_CONTEXT_REQUEST_ID_CHARS:
			return {"ok": false, "ids": [], "error": "追加情報IDが長すぎます。"}
		if not id.is_empty() and not allowed_ids.has(id):
			return {"ok": false, "ids": [], "error": "未知の追加情報ID `%s` が要求されました。" % id}
		if not id.is_empty() and not result.has(id):
			result.append(id)
	return {"ok": true, "ids": result, "error": ""}


static func extract_requested_ids(payload: Dictionary) -> Array:
	# 旧デバッグコードとの互換用です。Main.gdはvalidate_context_requestを使用します。
	var request_value: Variant = payload.get("context_request", {})
	if not (request_value is Dictionary):
		return []
	var ids_value: Variant = (request_value as Dictionary).get("required_ids", [])
	if not (ids_value is Array):
		return []
	var result: Array = []
	for id_value in (ids_value as Array).slice(0, MAX_CONTEXT_REQUEST_IDS):
		if id_value is String:
			var entity_id := (id_value as String).strip_edges()
			if not entity_id.is_empty() and entity_id.length() <= MAX_CONTEXT_REQUEST_ID_CHARS and not result.has(entity_id):
				result.append(entity_id)
	return result


static func _collect_entities(
	scenario: Dictionary,
	dynamic_world_value: Variant,
	state_values: Dictionary
) -> Array:
	# ----------------------------------------------------------
	# 未解禁の秘密を含むエンティティは、生成後に文章を拒否するのではなく
	# AIへ渡す索引そのものから除外します。これが秘密漏洩を防ぐ第一境界です。
	# ----------------------------------------------------------

	var entities: Array = []
	var section_types := {
		"locations": "location",
		"core_characters": "core_character",
		"items": "item",
		"story_objects": "story_object",
		"clues": "clue",
		"story_arcs": "story_arc",
		"story_beats": "story_beat"
	}
	for section_name in section_types.keys():
		for row_value in scenario.get(section_name, []):
			if typeof(row_value) != TYPE_DICTIONARY:
				continue
			if _contains_unrevealed_secret(row_value as Dictionary, scenario, state_values):
				continue
			var row := (row_value as Dictionary).duplicate(true)
			row["entity_type"] = section_types[section_name]
			entities.append(row)

	if typeof(dynamic_world_value) == TYPE_DICTIONARY:
		var dynamic_world := dynamic_world_value as Dictionary
		for section_name in ["characters", "locations", "items", "organizations", "facts"]:
			for row_value in dynamic_world.get(section_name, []):
				if typeof(row_value) != TYPE_DICTIONARY:
					continue
				if _contains_unrevealed_secret(row_value as Dictionary, scenario, state_values):
					continue
				var row := (row_value as Dictionary).duplicate(true)
				row["entity_type"] = "dynamic_%s" % section_name.trim_suffix("s")
				entities.append(row)
	return entities


static func _contains_unrevealed_secret(entity: Dictionary, scenario: Dictionary, state_values: Dictionary) -> bool:
	var serialized := JSON.stringify(entity).to_lower()
	for rule_value in scenario.get("secret_reveal_rules", []):
		if typeof(rule_value) != TYPE_DICTIONARY:
			continue
		var rule := rule_value as Dictionary
		var is_revealed := true
		for state_id_value in rule.get("required_state_ids", []):
			if not bool(state_values.get(str(state_id_value), false)):
				is_revealed = false
				break
		if is_revealed:
			continue

		# blocked_keyword_groupsは「各グループから1語以上を含む」ときに
		# その秘密を具体的に説明していると判定します。
		var all_groups_match := true
		var groups: Variant = rule.get("blocked_keyword_groups", [])
		if not (groups is Array) or (groups as Array).is_empty():
			continue
		for group_value in groups:
			if not (group_value is Array):
				all_groups_match = false
				break
			var group_matches := false
			for keyword_value in group_value:
				var keyword := str(keyword_value).strip_edges().to_lower()
				if not keyword.is_empty() and serialized.contains(keyword):
					group_matches = true
					break
			if not group_matches:
				all_groups_match = false
				break
		if all_groups_match:
			return true
	return false


static func _select_available_action_intents(
	scenario: Dictionary,
	snapshot: Dictionary,
	action_mode: String
) -> Array:
	# ----------------------------------------------------------
	# AIへ全意図を丸投げせず、現在地・会話相手・前提状態・所持品から
	# 今回成立し得る候補だけを送ります。未発見物の広い探索候補もここへ含めます。
	# ----------------------------------------------------------

	action_mode = "act" if action_mode == "inspect" else action_mode
	var result: Array = []
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var selected_character_id := str(snapshot.get("selected_character_id", ""))
	var state_values := snapshot.get("flags", {}) as Dictionary
	var inventory: Array = snapshot.get("inventory", [])
	var item_names := {}
	for item_value in scenario.get("items", []):
		if typeof(item_value) == TYPE_DICTIONARY:
			var item := item_value as Dictionary
			item_names[str(item.get("id", ""))] = str(item.get("name", item.get("id", "")))

	for intent_value in scenario.get("action_intents", []):
		if typeof(intent_value) != TYPE_DICTIONARY:
			continue
		var intent := intent_value as Dictionary
		var intent_id := str(intent.get("id", ""))
		if intent_id == "none":
			continue
		var allowed_modes: Array = intent.get("allowed_modes", [])
		if not allowed_modes.is_empty() and not allowed_modes.has(action_mode):
			continue
		var required_locations: Array = intent.get("required_location_ids", [])
		if not required_locations.is_empty() and not required_locations.has(current_location_id):
			continue
		var required_characters: Array = intent.get("required_character_ids", [])
		if not required_characters.is_empty() and not required_characters.has(selected_character_id):
			continue
		var prerequisites_met := true
		for state_id_value in intent.get("required_state_ids", []):
			if not bool(state_values.get(str(state_id_value), false)):
				prerequisites_met = false
				break
		if not prerequisites_met:
			continue
		for item_id_value in intent.get("required_item_ids", []):
			if not inventory.has(str(item_names.get(str(item_id_value), item_id_value))):
				prerequisites_met = false
				break
		if not prerequisites_met:
			continue
		var all_results_known := not (intent.get("state_updates", []) as Array).is_empty()
		for result_state_id in intent.get("state_updates", []):
			if not bool(state_values.get(str(result_state_id), false)):
				all_results_known = false
				break
		if all_results_known:
			continue
		var public_intent := _pick_fields(
			intent,
			[
				"id",
				"label",
				"description",
				"discoverable",
				"target_object_ids",
				"semantic_validation"
			]
		)
		# AIはフラグや所持品を直接編集せず、この効果IDを選ぶだけです。
		# 正式な更新内容はシナリオ原本からシステムが適用します。
		public_intent["effect_ids"] = ["intent:%s" % intent_id]
		result.append(public_intent)
	return result


static func _select_active_guidance(scenario: Dictionary, snapshot: Dictionary, action_mode: String) -> Array:
	# ----------------------------------------------------------
	# 箇条書きの選択肢を画面へ出す代わりに、現在の会話相手が自然な会話として
	# 伝えられる助言だけをAIへ渡します。未到達段階の助言は送信しません。
	# ----------------------------------------------------------

	if action_mode != "talk":
		return []
	var result: Array = []
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var selected_character_id := str(snapshot.get("selected_character_id", ""))
	var state_values := snapshot.get("flags", {}) as Dictionary
	for rule_value in scenario.get("guidance_rules", []):
		if typeof(rule_value) != TYPE_DICTIONARY:
			continue
		var rule := rule_value as Dictionary
		if str(rule.get("character_id", "")) != selected_character_id:
			continue
		var required_location_id := str(rule.get("required_location_id", ""))
		if not required_location_id.is_empty() and required_location_id != current_location_id:
			continue
		if not _state_condition_is_met(rule.get("when", {}), state_values):
			continue
		var blocked := false
		for forbidden_state_id in rule.get("forbidden_state_ids", []):
			if bool(state_values.get(str(forbidden_state_id), false)):
				blocked = true
				break
		if blocked:
			continue
		result.append(_pick_fields(rule, ["id", "purpose", "natural_guidance", "related_location_id"]))
		if result.size() >= 2:
			break
	return result


static func _state_condition_is_met(condition_value: Variant, state_values: Dictionary) -> bool:
	if not (condition_value is Dictionary):
		return true
	var condition := condition_value as Dictionary
	var has_condition := false
	for state_id_value in condition.get("all_state_ids", []):
		has_condition = true
		if not bool(state_values.get(str(state_id_value), false)):
			return false
	var any_groups: Variant = condition.get("any_all_state_ids", [])
	if any_groups is Array and not (any_groups as Array).is_empty():
		has_condition = true
		var any_met := false
		for group_value in any_groups:
			if not (group_value is Array):
				continue
			var group_met := true
			for state_id_value in group_value:
				if not bool(state_values.get(str(state_id_value), false)):
					group_met = false
					break
			if group_met:
				any_met = true
				break
		if not any_met:
			return false
	return true if has_condition else true


static func _build_bounded_scenario_core(scenario: Dictionary) -> Dictionary:
	# ----------------------------------------------------------
	# 長編シナリオでも毎ターン全設定を送らないよう、根幹情報だけを抜き出します。
	# 詳細な場所・人物・手掛かりはrelevant_entities側から取得します。
	# ----------------------------------------------------------

	return {
		"scenario": _pick_fields(scenario.get("scenario", {}), ["id", "title", "genre", "central_problem", "summary"]),
		"scale_profile": _pick_fields(scenario.get("scale_profile", {}), ["magnitude", "label", "expected_turns", "ending_count", "clue_density"]),
		"themes": _pick_fields(scenario.get("themes", {}), ["primary", "tone", "avoid"]),
		"world": _pick_fields(scenario.get("world", {}), ["name", "summary", "time_model", "immutable_rules"])
	}


static func _pick_fields(value: Variant, field_names: Array) -> Dictionary:
	var result := {}
	if not (value is Dictionary):
		return result
	var source := value as Dictionary
	for field_name in field_names:
		if source.has(field_name):
			result[field_name] = _bounded_context_value(source[field_name])
	return result


static func _bounded_context_value(value: Variant) -> Variant:
	if value is String:
		var text := value as String
		return text if text.length() <= 1200 else text.substr(0, 1200)
	if value is Array:
		var result: Array = []
		for entry_value in (value as Array).slice(0, 16):
			result.append(_bounded_context_value(entry_value))
		return result
	if value is Dictionary:
		var result := {}
		var source := value as Dictionary
		for key_value in source.keys().slice(0, 16):
			result[key_value] = _bounded_context_value(source[key_value])
		return result
	return value


static func _select_access_rules(scenario: Dictionary, snapshot: Dictionary, lowered_input: String) -> Array:
	var selected: Array = []
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var locations := _rows_by_id(scenario.get("locations", []))
	for rule_value in scenario.get("location_access_rules", []):
		if typeof(rule_value) != TYPE_DICTIONARY:
			continue
		var rule := rule_value as Dictionary
		var location_id := str(rule.get("location_id", ""))
		if location_id == current_location_id or (locations.has(location_id) and _input_mentions_entity(lowered_input, locations[location_id] as Dictionary)):
			selected.append(rule.duplicate(true))
	return selected


static func _select_memory(rows_value: Variant, user_text: String) -> Array:
	var result: Array = []
	if not (rows_value is Array):
		return result
	var rows := rows_value as Array
	var recent_start := maxi(rows.size() - RECENT_MEMORY_COUNT, 0)
	for index in range(recent_start, rows.size()):
		result.append(rows[index])

	var scored: Array = []
	for index in range(0, recent_start):
		var memory_text := _memory_search_text(rows[index])
		var score := _text_overlap_score(user_text, memory_text)
		score += _semantic_overlap_score(user_text, memory_text)
		if score > 0:
			scored.append({"score": score, "index": index, "text": rows[index]})
	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.score) == int(b.score):
			return int(a.index) > int(b.index)
		return int(a.score) > int(b.score)
	)
	for scored_value in scored.slice(0, RELEVANT_MEMORY_COUNT):
		var memory_value: Variant = (scored_value as Dictionary).get("text", "")
		if not result.has(memory_value):
			result.push_front(memory_value)
	return result


static func _memory_search_text(memory_value: Variant) -> String:
	# ----------------------------------------------------------
	# 新しい構造化記憶ではsummaryだけでなく、場所・人物・行動タグも検索へ使います。
	# 旧セーブの文字列記憶もそのまま扱えるため、移行時にデータを失いません。
	# ----------------------------------------------------------

	if memory_value is Dictionary:
		var row := memory_value as Dictionary
		var parts: Array = [
			str(row.get("summary", "")),
			str(row.get("location_id", "")),
			str(row.get("action_intent_id", ""))
		]
		for entity_id_value in row.get("entity_ids", []):
			parts.append(str(entity_id_value))
		for tag_value in row.get("semantic_tags", []):
			parts.append(str(tag_value))
		return " ".join(parts)
	return str(memory_value)


static func _text_overlap_score(left: String, right: String) -> int:
	var left_bigrams := _bigrams(left.to_lower())
	var right_bigrams := _bigrams(right.to_lower())
	var score := 0
	for gram in left_bigrams.keys():
		if right_bigrams.has(gram):
			score += 1
	return score


static func _semantic_overlap_score(left: String, right: String) -> int:
	# ----------------------------------------------------------
	# 日本語の代表的な言い換えを同じ概念へ正規化します。
	# 外部の埋め込みAPIを使わず、構造化記憶のID検索と併用する軽量方式です。
	# シナリオ生成を導入する段階では、この表をシナリオ側の語彙へ移せます。
	# ----------------------------------------------------------

	var concept_groups := {
		"offering": ["供え", "捧げ", "ささげ", "供物"],
		"herb": ["銀鈴草", "薬草", "銀色の草"],
		"bell": ["鐘", "かね", "ベル"],
		"investigate": ["調べ", "探索", "探す", "捜す", "さがす"],
		"move": ["行く", "向かう", "移動", "戻る", "帰る"],
		"talk": ["話す", "聞く", "尋ね", "相談"],
		"record": ["記録", "日記", "日誌", "書類"],
		"route": ["地図", "道順", "経路", "道筋"],
		"repair": ["修復", "直す", "治す", "鎮め"],
		"leave": ["去る", "離れる", "撤退", "立ち去る"]
	}
	var lowered_left := left.to_lower()
	var lowered_right := right.to_lower()
	var score := 0
	for aliases_value in concept_groups.values():
		var aliases := aliases_value as Array
		if _contains_any(lowered_left, aliases) and _contains_any(lowered_right, aliases):
			score += 6
	return score


static func _contains_any(text: String, candidates: Array) -> bool:
	for candidate_value in candidates:
		if text.contains(str(candidate_value).to_lower()):
			return true
	return false


static func _bigrams(text: String) -> Dictionary:
	var compact := ""
	for index in range(text.length()):
		var character := text.substr(index, 1)
		if not " \t\r\n、。,.!?！？「」『』()（）".contains(character):
			compact += character
	var result := {}
	for index in range(maxi(compact.length() - 1, 0)):
		result[compact.substr(index, 2)] = true
	return result


static func _rows_by_id(rows_value: Variant) -> Dictionary:
	var result := {}
	if not (rows_value is Array):
		return result
	for row_value in rows_value:
		if typeof(row_value) == TYPE_DICTIONARY:
			var entity_id := str((row_value as Dictionary).get("id", ""))
			if not entity_id.is_empty():
				result[entity_id] = row_value
	return result


static func _build_current_state(snapshot: Dictionary) -> Dictionary:
	return {
		"turn_count": snapshot.get("turn_count", 0),
		"current_location_id": snapshot.get("current_location_id", ""),
		"current_location_name": snapshot.get("current_location_name", ""),
		"selected_character_id": snapshot.get("selected_character_id", ""),
		"selected_character_name": snapshot.get("selected_character_name", ""),
		"available_character_ids": snapshot.get("available_character_ids_at_current_location", []),
		"state_values": snapshot.get("flags", {}),
		"inventory": snapshot.get("inventory", []),
		"ending_reached": snapshot.get("ending_reached", false),
		"ending_id": snapshot.get("ending_id", ""),
		"location_access": snapshot.get("locations", []),
		"visited_location_ids": snapshot.get("visited_location_ids", [])
	}


static func _select_endings(scenario: Dictionary, snapshot: Dictionary, lowered_input: String) -> Array:
	# ----------------------------------------------------------
	# 全エンディングを開始時から渡すと、未発見の儀式や真相がAIへ漏れます。
	# 現在の正式状態で構造条件を満たし得るaction型だけを候補として渡します。
	# 本文は確定時にシステムが表示するため、AIへepilogueは送りません。
	# ----------------------------------------------------------

	var current_location_id := str(snapshot.get("current_location_id", ""))
	var state_values := snapshot.get("flags", {}) as Dictionary
	var inventory: Array = snapshot.get("inventory", [])
	var item_names := {}
	for item_value in scenario.get("items", []):
		if typeof(item_value) == TYPE_DICTIONARY:
			var item := item_value as Dictionary
			item_names[str(item.get("id", ""))] = str(item.get("name", item.get("id", "")))

	var selected: Array = []
	for ending_value in scenario.get("endings", []):
		if typeof(ending_value) != TYPE_DICTIONARY:
			continue
		var ending := ending_value as Dictionary
		if str(ending.get("trigger_mode", "")) != "action":
			continue
		var requirements := ending.get("hard_requirements", {}) as Dictionary
		var required_location_id := str(requirements.get("required_location_id", ""))
		if not required_location_id.is_empty() and required_location_id != current_location_id:
			continue
		var eligible := true
		for state_id_value in requirements.get("required_state_ids", []):
			if not bool(state_values.get(str(state_id_value), false)):
				eligible = false
				break
		if not eligible:
			continue
		for state_id_value in requirements.get("forbidden_state_ids", []):
			if bool(state_values.get(str(state_id_value), false)):
				eligible = false
				break
		if not eligible:
			continue
		for item_id_value in requirements.get("required_item_ids", []):
			var item_name := str(item_names.get(str(item_id_value), item_id_value))
			if not inventory.has(item_name):
				eligible = false
				break
		if eligible:
			selected.append(_pick_fields(
				ending,
				[
					"id",
					"title",
					"hard_requirements",
					"semantic_requirement",
					"priority",
					"ai_judgment_required"
				]
			))
		if selected.size() >= 8:
			break
	return selected


static func _build_confirmed_facts(scenario: Dictionary, snapshot: Dictionary) -> Array:
	# 成立済み状態だけをプレイヤー向け説明へ変換します。未成立IDは送信しません。
	var facts: Array = []
	var state_values := snapshot.get("flags", {}) as Dictionary
	for state_value in scenario.get("state_definitions", []):
		if not (state_value is Dictionary):
			continue
		var state := state_value as Dictionary
		var state_id := str(state.get("id", ""))
		if bool(state_values.get(state_id, false)):
			facts.append({
				"id": state_id,
				"description": str(state.get("description", state_id))
			})
	return facts


static func _select_available_moves(scenario: Dictionary, snapshot: Dictionary) -> Array:
	# ----------------------------------------------------------
	# 現在地と接続され、かつプレイヤーが認知済みの場所だけを候補にします。
	# unlocked=falseでも、道順判明後の警告付き侵入などを処理できるよう候補へ残します。
	# ----------------------------------------------------------

	var result: Array = []
	var current_location_id := str(snapshot.get("current_location_id", ""))
	var current_row := _find_row_by_id(scenario.get("locations", []), current_location_id)
	var dynamic_world := snapshot.get("dynamic_world", {}) as Dictionary
	var dynamic_locations: Variant = dynamic_world.get("locations", [])
	if current_row.is_empty():
		current_row = _find_row_by_id(dynamic_locations, current_location_id)
	var connected_ids: Array = current_row.get("connected_location_ids", []).duplicate()
	# 固定場所の原本は動的場所のIDで書き換えません。
	# 代わりに、動的場所側から現在地へ接続されている補助舞台を候補へ足します。
	if dynamic_locations is Array:
		for location_value in dynamic_locations:
			if location_value is Dictionary:
				var dynamic_location := location_value as Dictionary
				if (dynamic_location.get("connected_location_ids", []) as Array).has(current_location_id):
					var dynamic_id := str(dynamic_location.get("id", ""))
					if not connected_ids.has(dynamic_id):
						connected_ids.append(dynamic_id)
	var access_by_id := {}
	for access_value in snapshot.get("locations", []):
		if access_value is Dictionary:
			access_by_id[str((access_value as Dictionary).get("id", ""))] = access_value
	for location_id_value in connected_ids:
		var location_id := str(location_id_value)
		var access := access_by_id.get(location_id, {}) as Dictionary
		if not bool(access.get("known", false)):
			continue
		var location := _find_row_by_id(scenario.get("locations", []), location_id)
		if location.is_empty():
			location = _find_row_by_id(dynamic_locations, location_id)
		if location.is_empty():
			continue
		result.append({
			"id": location_id,
			"name": location.get("name", location_id),
			"aliases": location.get("aliases", []),
			"route_known": bool(access.get("route_known", false)),
			"unlocked": bool(access.get("unlocked", false))
		})
	return result


static func _select_scene_affordances(current_location: Dictionary) -> Array:
	var result: Array = []
	for affordance_value in current_location.get("scene_affordances", []):
		if not (affordance_value is Dictionary):
			continue
		var affordance := affordance_value as Dictionary
		result.append(_pick_fields(affordance, ["id", "label", "description", "aliases"]))
	return result


static func _find_row_by_id(rows_value: Variant, target_id: String) -> Dictionary:
	if not (rows_value is Array):
		return {}
	for row_value in rows_value:
		if row_value is Dictionary and str((row_value as Dictionary).get("id", "")) == target_id:
			return row_value as Dictionary
	return {}


static func _build_compact_index(entities: Array) -> Array:
	var rows: Array = []
	for entity_value in entities:
		if rows.size() >= MAX_CONTEXT_INDEX_ROWS:
			break
		var entity := entity_value as Dictionary
		rows.append({
			"id": entity.get("id", ""),
			"type": entity.get("entity_type", ""),
			"label": entity.get("name", entity.get("title", entity.get("id", ""))),
			"summary": entity.get("summary", entity.get("description", entity.get("purpose", ""))),
			"tags": entity.get("tags", [])
		})
	return rows


static func _input_mentions_entity(lowered_input: String, entity: Dictionary) -> bool:
	for candidate in [entity.get("name", ""), entity.get("title", ""), entity.get("id", "")]:
		var candidate_text := str(candidate).strip_edges().to_lower()
		if candidate_text.length() >= 2 and lowered_input.contains(candidate_text):
			return true
	for alias in entity.get("aliases", []):
		var alias_text := str(alias).strip_edges().to_lower()
		if alias_text.length() >= 2 and lowered_input.contains(alias_text):
			return true
	return false


static func _add_score(scores: Dictionary, id: String, amount: int) -> void:
	if id.is_empty():
		return
	scores[id] = int(scores.get(id, 0)) + amount


static func _take_last(rows_value: Variant, count: int) -> Array:
	var result: Array = []
	if not (rows_value is Array):
		return result
	var rows := rows_value as Array
	var start_index := maxi(rows.size() - count, 0)
	for index in range(start_index, rows.size()):
		result.append(rows[index])
	return result


static func _collect_ids(rows_value: Variant) -> Array:
	var ids: Array = []
	if not (rows_value is Array):
		return ids
	for row_value in rows_value:
		if typeof(row_value) != TYPE_DICTIONARY:
			continue
		var id := str((row_value as Dictionary).get("id", ""))
		if not id.is_empty():
			ids.append(id)
	return ids


static func _collect_system_owned_state_ids(rows_value: Variant) -> Array:
	var ids: Array = []
	if not (rows_value is Array):
		return ids
	for row_value in rows_value:
		if typeof(row_value) != TYPE_DICTIONARY:
			continue
		var row := row_value as Dictionary
		if str(row.get("owner", "ai_proposed")) == "system":
			ids.append(str(row.get("id", "")))
	return ids
