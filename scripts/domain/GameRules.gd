extends RefCounted


# ==========================================================
# ゲームルール層
# 検証済みの判断とシナリオ原本だけを根拠に、正式状態を更新します。
# UIノード、HTTP通信、入力欄の状態には依存しません。
# ==========================================================


var session
var scenario_data: Dictionary = {}
var debug_enabled: bool = false
var character_factory: Callable
var location_factory: Callable


func _init(
	p_session = null,
	p_scenario_data: Dictionary = {},
	p_debug_enabled: bool = false,
	p_character_factory: Callable = Callable(),
	p_location_factory: Callable = Callable()
) -> void:
	configure(
		p_session,
		p_scenario_data,
		p_debug_enabled,
		p_character_factory,
		p_location_factory
	)


func configure(
	p_session,
	p_scenario_data: Dictionary,
	p_debug_enabled: bool = false,
	p_character_factory: Callable = Callable(),
	p_location_factory: Callable = Callable()
) -> void:
	session = p_session
	scenario_data = p_scenario_data
	debug_enabled = p_debug_enabled
	if p_character_factory.is_valid():
		character_factory = p_character_factory
	if p_location_factory.is_valid():
		location_factory = p_location_factory


func apply_validated_turn_decision(
	decision: Dictionary,
	user_text: String,
	action_mode: String,
	request_id: String,
	player_label: String
) -> Dictionary:
	# AIが選んだeffect_idを、シナリオ原本の正式効果へ引き直して適用します。
	var intent_id := str(decision.get("intent_id", "none"))
	var outcome := str(decision.get("outcome", "failure"))
	var effect_ids: Array = decision.get("effect_ids", [])
	var accepted_effect := (
		effect_ids.has("intent:%s" % intent_id)
		and outcome in ["success", "partial_success"]
	)
	var pre_action_inventory: Array = session.inventory.duplicate(true)

	session.last_director_payload = {
		"_request_id": request_id,
		"turn_decision": decision.duplicate(true)
	}
	session.append_log(player_label, user_text.strip_edges())

	if accepted_effect:
		apply_intent_effect_from_scenario(intent_id)
	var authorized_knowledge_ids := apply_discovered_knowledge(
		decision.get("knowledge_ids", []),
		intent_id if accepted_effect else ""
	)
	apply_character_state_updates(decision.get("character_state_updates", []))
	apply_world_updates(decision.get("world_updates", {}))
	session.last_director_payload["authorized_knowledge_ids"] = authorized_knowledge_ids.duplicate()
	apply_action_interpretation({
		"intent_id": intent_id,
		"confidence": 1.0 if intent_id != "none" else 0.0,
		"reason": str(decision.get("reason", ""))
	})
	if accepted_effect:
		apply_system_action_effects(intent_id)
	sync_inventory_state_links()
	sync_location_access_rules()

	var decision_type := str(decision.get("decision_type", ""))
	var target := decision.get("target", {}) as Dictionary
	if decision_type == "world_move":
		process_requested_movement(str(target.get("id", "")), intent_id, "move", user_text, true)
	elif decision_type == "scene_move":
		apply_scene_position(target)

	evaluate_endings_after_turn(
		intent_id,
		action_mode,
		str(decision.get("ending_candidate_id", "")),
		pre_action_inventory
	)
	record_structured_memory(decision, user_text)
	return {
		"applied": true,
		"ending_reached": session.ending_reached,
		"needs_clarification": bool(decision.get("needs_clarification", false)),
		"authorized_knowledge_ids": authorized_knowledge_ids
	}


func apply_discovered_knowledge(knowledge_ids_value: Variant, accepted_intent_id: String = "") -> Array:
	var authorized_ids: Array = []
	if knowledge_ids_value is Array:
		for knowledge_id_value in knowledge_ids_value:
			var knowledge_id := str(knowledge_id_value)
			if session.knowledge_definitions.has(knowledge_id) and not authorized_ids.has(knowledge_id):
				authorized_ids.append(knowledge_id)
	if not accepted_intent_id.is_empty():
		var intent := find_action_intent_row(accepted_intent_id)
		for knowledge_id_value in intent.get("reveal_knowledge_ids", []):
			var knowledge_id := str(knowledge_id_value)
			if session.knowledge_definitions.has(knowledge_id) and not authorized_ids.has(knowledge_id):
				authorized_ids.append(knowledge_id)
	for knowledge_id in authorized_ids:
		if not session.discovered_knowledge_ids.has(knowledge_id):
			session.discovered_knowledge_ids.append(knowledge_id)
	return authorized_ids


func apply_character_state_updates(updates_value: Variant) -> void:
	if not (updates_value is Array):
		return
	for update_value in updates_value:
		if not (update_value is Dictionary):
			continue
		var update := update_value as Dictionary
		var character_id := str(update.get("character_id", ""))
		if not session.character_states.has(character_id):
			continue
		var state := session.character_states[character_id] as Dictionary
		state["trust"] = clampi(int(state.get("trust", 0)) + int(update.get("trust_delta", 0)), -3, 3)
		state["fear"] = clampi(int(state.get("fear", 0)) + int(update.get("fear_delta", 0)), 0, 3)
		state["cooperation"] = clampi(int(state.get("cooperation", 0)) + int(update.get("cooperation_delta", 0)), -3, 3)
		state["temporary_emotion"] = str(update.get("temporary_emotion", "")).left(80)
		var attitude_tag := str(update.get("attitude_tag", "")).strip_edges().left(40)
		var attitude_tags: Array = state.get("attitude_tags", [])
		if not attitude_tag.is_empty() and not attitude_tags.has(attitude_tag):
			attitude_tags.append(attitude_tag)
		if attitude_tags.size() > 8:
			attitude_tags = attitude_tags.slice(attitude_tags.size() - 8)
		state["attitude_tags"] = attitude_tags
		session.character_states[character_id] = state


func apply_intent_effect_from_scenario(intent_id: String) -> void:
	var intent := find_action_intent_row(intent_id)
	if intent.is_empty():
		return
	var flag_updates: Array = []
	for state_id_value in intent.get("state_updates", []):
		flag_updates.append({
			"id": str(state_id_value),
			"value": true,
			"reason": "検証済み行動 `%s` の正式効果" % intent_id
		})
	apply_flag_updates(flag_updates)

	var add_names: Array = []
	for item_id_value in intent.get("inventory_add_item_ids", []):
		add_names.append(get_scenario_item_name(str(item_id_value)))
	apply_inventory_add(add_names)

	var remove_names: Array = []
	for item_id_value in intent.get("inventory_remove_item_ids", intent.get("consume_item_ids", [])):
		remove_names.append(get_scenario_item_name(str(item_id_value)))
	apply_inventory_remove(remove_names)


func find_action_intent_row(intent_id: String) -> Dictionary:
	for intent_value in scenario_data.get("action_intents", []):
		if intent_value is Dictionary and str((intent_value as Dictionary).get("id", "")) == intent_id:
			return intent_value as Dictionary
	return {}


func apply_scene_position(target: Dictionary) -> void:
	session.scene_position = {
		"id": str(target.get("id", "")),
		"label": str(target.get("label", "")),
		"location_id": session.current_location_id,
		"entered_turn": session.turn_count + 1
	}


func record_structured_memory(decision: Dictionary, user_text: String) -> void:
	var intent_id := str(decision.get("intent_id", "none"))
	var effect_ids: Array = decision.get("effect_ids", [])
	var decision_type := str(decision.get("decision_type", ""))
	var is_important := not effect_ids.is_empty() or not str(decision.get("ending_candidate_id", "")).is_empty()
	if decision_type == "scene_move":
		is_important = true
	if not is_important or intent_id in ["none", "move_to_location"]:
		return
	var target := decision.get("target", {}) as Dictionary
	var entity_ids: Array = []
	var target_id := str(target.get("id", ""))
	if not target_id.is_empty():
		entity_ids.append(target_id)
	var event := {
		"id": "memory_%08d_%s" % [session.turn_count + 1, intent_id],
		"summary": user_text.strip_edges().left(500),
		"action_intent_id": intent_id,
		"location_id": session.current_location_id,
		"entity_ids": entity_ids,
		"semantic_tags": [str(decision.get("decision_type", "")), str(decision.get("outcome", ""))],
		"importance": 5 if not str(decision.get("ending_candidate_id", "")).is_empty() else 3,
		"turn": session.turn_count + 1
	}
	session.memory_events.append(event)
	session.add_memory(str(event.get("summary", "")))


func apply_state_updates(update_data: Variant) -> String:
	if not (update_data is Dictionary):
		return ""
	apply_flag_updates(update_data.get("flags", []))
	apply_inventory_add(update_data.get("inventory_add", []))
	apply_inventory_remove(update_data.get("inventory_remove", []))
	apply_memory_updates(update_data.get("memory_log_add", []))
	apply_selected_character_update(update_data.get("selected_character_id", ""))
	apply_location_access_updates(update_data.get("location_updates", []))
	return str(update_data.get("requested_location_id", update_data.get("location_id", ""))).strip_edges()


func apply_flag_updates(flag_updates: Variant) -> void:
	if not (flag_updates is Array):
		return
	for entry_value in flag_updates:
		if not (entry_value is Dictionary):
			continue
		var entry := entry_value as Dictionary
		var flag_id := _sanitize_flag_id(str(entry.get("id", "")))
		if flag_id.is_empty():
			continue
		if not session.flags.has(flag_id):
			if debug_enabled:
				session.append_log("system", "未知の flag `%s` は無視しました。" % flag_id)
			continue
		if session.system_owned_state_ids.has(flag_id):
			if debug_enabled:
				session.append_log("system", "system-owned flag `%s` の直接更新は無視しました。" % flag_id)
			continue
		var value := _to_bool(entry.get("value", false))
		var definition := session.state_definitions.get(flag_id, {}) as Dictionary
		if not value and str(definition.get("mutation", "monotonic")) != "mutable":
			continue
		var previous_value: bool = bool(session.get_flag(flag_id))
		session.set_flag(flag_id, value)
		if previous_value == value:
			continue
		var reason := str(entry.get("reason", "")).strip_edges()
		if debug_enabled and not reason.is_empty():
			session.append_log("flag", "%s = %s (%s)" % [flag_id, value, reason])
		elif debug_enabled:
			session.append_log("flag", "%s = %s" % [flag_id, value])
		else:
			session.append_log("system", "進展: %s" % get_state_display_description(flag_id))


func apply_inventory_add(items: Variant) -> void:
	if not (items is Array):
		return
	for item in items:
		var item_name := str(item).strip_edges()
		if item_name.is_empty() or session.inventory_has(item_name):
			continue
		session.inventory.append(item_name)
		session.append_log("inventory", "%s を入手した。" % item_name)


func apply_inventory_remove(items: Variant) -> void:
	if not (items is Array):
		return
	for item in items:
		var item_name := str(item).strip_edges()
		if item_name.is_empty() or not session.inventory_has(item_name):
			continue
		session.inventory.erase(item_name)
		mark_inventory_item_as_previously_granted(item_name)
		session.append_log("inventory", "%s を失った。" % item_name)


func mark_inventory_item_as_previously_granted(item_name: String) -> void:
	for link_value in scenario_data.get("state_item_links", []):
		if not (link_value is Dictionary):
			continue
		var link := link_value as Dictionary
		if str(link.get("sync_mode", "grant_once")) != "grant_once":
			continue
		if get_scenario_item_name(str(link.get("item_id", ""))) == item_name:
			session.inventory_state_grants[str(link.get("state_id", ""))] = true


func apply_memory_updates(memory_updates: Variant) -> void:
	if not (memory_updates is Array):
		return
	for entry in memory_updates:
		session.add_memory(str(entry))


func apply_world_updates(world_updates_value: Variant) -> void:
	if not (world_updates_value is Dictionary):
		return
	var world_updates := world_updates_value as Dictionary
	for character_value in world_updates.get("characters_add", []):
		if not (character_value is Dictionary):
			continue
		var character_row := (character_value as Dictionary).duplicate(true)
		var character_id := str(character_row.get("id", ""))
		if character_id.is_empty() or session.characters.has(character_id):
			continue
		(session.dynamic_world["characters"] as Array).append(character_row)
		register_dynamic_character(character_row)
		session.append_log("system", "動的人物 `%s`（%s）が登場しました。" % [character_row.get("name", character_id), character_row.get("role", "役割不明")])
	for location_value in world_updates.get("locations_add", []):
		if not (location_value is Dictionary):
			continue
		var location_row := (location_value as Dictionary).duplicate(true)
		if dynamic_world_has_id(str(location_row.get("id", ""))):
			continue
		(session.dynamic_world["locations"] as Array).append(location_row)
		register_dynamic_location(location_row)
	for rumor_value in world_updates.get("rumors_add", []):
		if not (rumor_value is Dictionary):
			continue
		var rumor := (rumor_value as Dictionary).duplicate(true)
		if dynamic_world_has_id(str(rumor.get("id", ""))):
			continue
		(session.dynamic_world["rumors"] as Array).append(rumor)


func register_dynamic_world_entities() -> void:
	for section_name in ["characters", "locations", "items", "organizations", "facts", "rumors"]:
		if not session.dynamic_world.has(section_name) or not (session.dynamic_world[section_name] is Array):
			session.dynamic_world[section_name] = []
	for character_value in session.dynamic_world.get("characters", []):
		if character_value is Dictionary:
			register_dynamic_character(character_value as Dictionary)
	for location_value in session.dynamic_world.get("locations", []):
		if location_value is Dictionary:
			register_dynamic_location(location_value as Dictionary)


func register_dynamic_character(character_row: Dictionary) -> void:
	var character_id := str(character_row.get("id", ""))
	if character_id.is_empty() or session.characters.has(character_id):
		return
	if not (character_row.get("available_location_ids", []) is Array) or not character_factory.is_valid():
		return
	var character = character_factory.call(character_row)
	if character == null:
		return
	session.characters[character_id] = character
	if not session.character_states.has(character_id):
		session.character_states[character_id] = {
			"trust": 0,
			"fear": 0,
			"cooperation": 0,
			"temporary_emotion": "",
			"attitude_tags": []
		}


func register_dynamic_location(location_row: Dictionary) -> void:
	var location_id := str(location_row.get("id", ""))
	if location_id.is_empty() or session.locations.has(location_id) or not location_factory.is_valid():
		return
	var location = location_factory.call(location_row)
	if location != null:
		session.locations[location_id] = location


func dynamic_world_has_id(entity_id: String) -> bool:
	if entity_id.is_empty():
		return true
	for section_name in ["characters", "locations", "items", "organizations", "facts", "rumors"]:
		for row_value in session.dynamic_world.get(section_name, []):
			if row_value is Dictionary and str((row_value as Dictionary).get("id", "")) == entity_id:
				return true
	return false


func apply_selected_character_update(character_value: Variant) -> void:
	var character_id := str(character_value).strip_edges()
	if character_id.is_empty():
		return
	if not session.characters.has(character_id):
		session.append_log("system", "未知の selected_character_id `%s` は無視しました。" % character_id)
		return
	if not session.is_character_available_here(character_id):
		session.append_log("system", "現在地では `%s` を会話相手にできないため、selected_character_id の更新を無視しました。" % session.get_character_name(character_id))
		return
	session.selected_character_id = character_id


func apply_location_access_updates(location_updates: Variant) -> void:
	if not (location_updates is Array):
		return
	for entry_value in location_updates:
		if not (entry_value is Dictionary):
			continue
		var entry := entry_value as Dictionary
		var location_id := str(entry.get("id", "")).strip_edges()
		if location_id.is_empty():
			continue
		if not session.locations.has(location_id):
			session.append_log("system", "未知の location_update `%s` は無視しました。" % location_id)
			continue
		var location = session.locations[location_id]
		if location.is_story_core:
			session.append_log("system", "story_core location `%s` の直接更新は無視しました。" % location_id)
			continue
		var changed_parts: Array = []
		if _to_bool(entry.get("known", false)) and not location.known:
			location.known = true
			changed_parts.append("known")
		if _to_bool(entry.get("route_known", false)) and location.known and not location.route_known:
			location.route_known = true
			changed_parts.append("route_known")
		if _to_bool(entry.get("unlocked", false)) and location.known and location.route_known and not location.unlocked:
			location.unlocked = true
			changed_parts.append("unlocked")
		if not changed_parts.is_empty():
			var reason := str(entry.get("reason", "")).strip_edges()
			var message := "%s のアクセス情報を更新した: %s" % [location.name, ", ".join(changed_parts)]
			if not reason.is_empty():
				message = "%s (%s)" % [message, reason]
			session.append_log("system", message)


func apply_action_interpretation(action_data: Variant) -> String:
	if not (action_data is Dictionary):
		session.last_action_intent_id = ""
		session.last_action_intent_reason = ""
		return ""
	var intent_id := _normalize_action_intent_id(str(action_data.get("intent_id", "")))
	var confidence := _coerce_confidence(action_data.get("confidence", 0.0))
	var reason := str(action_data.get("reason", "")).strip_edges()
	if intent_id == "none" or confidence < 0.5:
		session.last_action_intent_id = ""
		session.last_action_intent_reason = reason
		return ""
	session.last_action_intent_id = intent_id
	session.last_action_intent_reason = reason
	return intent_id


func apply_system_action_effects(action_intent_id: String) -> void:
	if action_intent_id.is_empty():
		return
	for intent_value in scenario_data.get("action_intents", []):
		if not (intent_value is Dictionary):
			continue
		var intent := intent_value as Dictionary
		if str(intent.get("id", "")) != action_intent_id:
			continue
		var system_updates: Variant = intent.get("system_state_updates", {})
		if not (system_updates is Dictionary):
			return
		for state_id_value in (system_updates as Dictionary).keys():
			var state_id := str(state_id_value)
			if not session.flags.has(state_id) or not session.system_owned_state_ids.has(state_id):
				continue
			var next_value := _to_bool((system_updates as Dictionary)[state_id])
			if session.get_flag(state_id) == next_value:
				continue
			session.set_flag(state_id, next_value)
			if debug_enabled:
				session.append_log("system", "%s = %s（行動意図 `%s` の正式効果）" % [state_id, next_value, action_intent_id])
			else:
				session.append_log("system", "状態変化: %s" % get_state_display_description(state_id))
		var followup_message := str(intent.get("followup_message", "")).strip_edges()
		if not followup_message.is_empty():
			session.append_log("system", followup_message)
		return


func sync_inventory_state_links() -> void:
	var item_names := {}
	for item_value in scenario_data.get("items", []):
		if item_value is Dictionary:
			var item := item_value as Dictionary
			item_names[str(item.get("id", ""))] = str(item.get("name", item.get("id", "")))
	for link_value in scenario_data.get("state_item_links", []):
		if not (link_value is Dictionary):
			continue
		var link := link_value as Dictionary
		var state_id := str(link.get("state_id", ""))
		var item_id := str(link.get("item_id", ""))
		var item_name := str(item_names.get(item_id, item_id))
		if state_id.is_empty() or item_name.is_empty() or not session.flags.has(state_id):
			continue
		var should_be_present: bool = bool(session.get_flag(state_id)) == _to_bool(link.get("present_when", true))
		var sync_mode := str(link.get("sync_mode", "grant_once"))
		if sync_mode == "grant_once":
			if should_be_present and not bool(session.inventory_state_grants.get(state_id, false)):
				if not session.inventory_has(item_name):
					session.inventory.append(item_name)
					session.append_log("inventory", "%s を入手した。（状態との初回同期）" % item_name)
				session.inventory_state_grants[state_id] = true
			continue
		if should_be_present and not session.inventory_has(item_name):
			session.inventory.append(item_name)
			session.append_log("inventory", "%s を入手した。（状態との整合性を同期）" % item_name)
		elif not should_be_present and session.inventory_has(item_name):
			session.inventory.erase(item_name)
			session.append_log("inventory", "%s を所持品から除いた。（状態との整合性を同期）" % item_name)


func sync_location_access_rules() -> void:
	for rule_value in scenario_data.get("location_access_rules", []):
		if not (rule_value is Dictionary):
			continue
		var rule := rule_value as Dictionary
		var location_id := str(rule.get("location_id", ""))
		if not session.locations.has(location_id):
			continue
		var location = session.locations[location_id]
		var messages := rule.get("messages", {}) as Dictionary
		if not location.known and state_condition_is_met(rule.get("known_when", {})):
			location.known = true
			_append_optional_system_message(str(messages.get("known", "")))
		if location.known and not location.route_known and state_condition_is_met(rule.get("route_known_when", {})):
			location.route_known = true
			_append_optional_system_message(str(messages.get("route_known", "")))
		if location.route_known and not location.unlocked and state_condition_is_met(rule.get("unlocked_when", {})):
			location.unlocked = true
			_append_optional_system_message(str(messages.get("unlocked", "")))


func state_condition_is_met(condition_value: Variant) -> bool:
	if not (condition_value is Dictionary):
		return false
	var condition := condition_value as Dictionary
	var has_rule := false
	var all_state_ids: Variant = condition.get("all_state_ids", [])
	if all_state_ids is Array and not (all_state_ids as Array).is_empty():
		has_rule = true
		for state_id in all_state_ids:
			if not session.get_flag(str(state_id)):
				return false
	var any_groups: Variant = condition.get("any_all_state_ids", [])
	if any_groups is Array and not (any_groups as Array).is_empty():
		has_rule = true
		var any_group_met := false
		for group_value in any_groups:
			if not (group_value is Array):
				continue
			var group_met := true
			for state_id in group_value:
				if not session.get_flag(str(state_id)):
					group_met = false
					break
			if group_met:
				any_group_met = true
				break
		if not any_group_met:
			return false
	return has_rule


func find_location_access_rule(location_id: String) -> Dictionary:
	for rule_value in scenario_data.get("location_access_rules", []):
		if rule_value is Dictionary and str((rule_value as Dictionary).get("location_id", "")) == location_id:
			return rule_value as Dictionary
	return {}


func process_requested_movement(
	requested_location_id: String,
	action_intent_id: String = "",
	action_mode: String = "",
	user_text: String = "",
	target_was_validated: bool = false
) -> bool:
	var location_id := requested_location_id.strip_edges()
	if location_id.is_empty():
		return false
	if action_mode != "move":
		session.append_log("system", "移動モード以外の requested_location_id は無視しました。")
		return false
	if not session.locations.has(location_id):
		session.append_log("system", "未知の requested_location_id `%s` は無視しました。" % location_id)
		return false
	var location = session.locations[location_id]
	if not target_was_validated and not user_text.strip_edges().is_empty() and not input_mentions_location(user_text, location_id):
		session.append_log("system", "入力文に移動先 %s が明示されていないため、移動提案を無視しました。" % location.name)
		return false
	if session.current_location_id != location_id and not locations_are_connected(session.current_location_id, location_id):
		session.append_log("system", "%s から %s へ直接移動できる経路はありません。" % [session.get_location_name(), location.name])
		return false
	if not location.known:
		session.append_log("system", "%s はまだ正式に認知されていないため移動できません。" % location.name)
		return false
	if location.is_story_core and not location.can_player_enter():
		if location.route_known and not location.unlocked:
			var access_rule := find_location_access_rule(location.id)
			if not access_rule.is_empty() and access_rule.get("unsafe_entry", null) is Dictionary:
				attempt_locked_location_progression(location, access_rule)
			else:
				session.append_log("system", "%s へ向かうには、まだ正式条件が足りません。" % location.name)
		else:
			session.append_log("system", "%s への移動条件がまだ整っていません。" % location.name)
		return false
	return move_player_to_location(location)


func locations_are_connected(from_location_id: String, to_location_id: String) -> bool:
	var all_location_rows: Array = scenario_data.get("locations", []).duplicate()
	all_location_rows.append_array(session.dynamic_world.get("locations", []))
	for location_value in all_location_rows:
		if not (location_value is Dictionary):
			continue
		var location := location_value as Dictionary
		if str(location.get("id", "")) == from_location_id:
			return (location.get("connected_location_ids", []) as Array).has(to_location_id)
		if str(location.get("id", "")) == to_location_id and (location.get("connected_location_ids", []) as Array).has(from_location_id):
			return true
	return false


func input_mentions_location(user_text: String, location_id: String) -> bool:
	var lowered := user_text.to_lower()
	var all_location_rows: Array = scenario_data.get("locations", []).duplicate()
	all_location_rows.append_array(session.dynamic_world.get("locations", []))
	for location_value in all_location_rows:
		if not (location_value is Dictionary):
			continue
		var location := location_value as Dictionary
		if str(location.get("id", "")) != location_id:
			continue
		for candidate in [location.get("id", ""), location.get("name", "")]:
			var candidate_text := str(candidate).strip_edges().to_lower()
			if not candidate_text.is_empty() and lowered.contains(candidate_text):
				return true
		for alias_value in location.get("aliases", []):
			var alias := str(alias_value).strip_edges().to_lower()
			if not alias.is_empty() and lowered.contains(alias):
				return true
	return false


func move_player_to_location(location, narration_override: String = "") -> bool:
	if session.current_location_id == location.id:
		return false
	var from_location_id: String = str(session.current_location_id)
	var is_first_visit: bool = not session.visited_location_ids.has(location.id)
	session.current_location_id = location.id
	session.scene_position = {}
	var movement_narration := narration_override.strip_edges()
	if movement_narration.is_empty():
		movement_narration = get_location_arrival_narration(from_location_id, location.id, is_first_visit)
	session.append_log("narrator", movement_narration)
	if is_first_visit:
		session.visited_location_ids.append(location.id)
	session.sync_selected_character_for_current_location()
	var access_rule := find_location_access_rule(location.id)
	for state_id_value in access_rule.get("on_entry_state_ids", []):
		var state_id := str(state_id_value)
		if session.flags.has(state_id) and not session.get_flag(state_id):
			session.set_flag(state_id, true)
			if debug_enabled:
				session.append_log("flag", "%s = true" % state_id)
			else:
				session.append_log("system", "進展: %s" % get_state_display_description(state_id))
	return true


func get_location_arrival_narration(from_location_id: String, to_location_id: String, is_first_visit: bool = false) -> String:
	var all_location_rows: Array = scenario_data.get("locations", []).duplicate()
	all_location_rows.append_array(session.dynamic_world.get("locations", []))
	for location_value in all_location_rows:
		if not (location_value is Dictionary):
			continue
		var location := location_value as Dictionary
		if str(location.get("id", "")) != to_location_id:
			continue
		var transition_rows: Variant = location.get("arrival_narration_by_origin", {})
		if transition_rows is Dictionary:
			var origin_text := str((transition_rows as Dictionary).get(from_location_id, "")).strip_edges()
			if not origin_text.is_empty():
				return origin_text
		var visit_field := "first_visit_narration" if is_first_visit else "revisit_narration"
		var visit_text := str(location.get(visit_field, "")).strip_edges()
		if not visit_text.is_empty():
			return visit_text
		var fixed_text := str(location.get("arrival_narration", "")).strip_edges()
		if not fixed_text.is_empty():
			return fixed_text
		return "あなたは %s へ移動した。%s" % [str(location.get("name", to_location_id)), str(location.get("description", ""))]
	return "あなたは別の場所へ移動した。"


func attempt_locked_location_progression(location, access_rule: Dictionary) -> void:
	if not location.route_known:
		session.append_log("system", "%s への道順が分からないため、まだ踏み込めません。" % location.name)
		return
	if location.unlocked:
		session.append_log("system", "%s へ安全に向かう条件が整っています。通常移動してください。" % location.name)
		return
	var unsafe_entry := access_rule.get("unsafe_entry", {}) as Dictionary
	var warning_id := str(unsafe_entry.get("warning_id", "%s_warning" % location.id))
	if not _to_bool(session.one_time_warnings.get(warning_id, false)):
		session.one_time_warnings[warning_id] = true
		if warning_id == "bell_tower_unprepared":
			session.bell_tower_warning_shown = true
		session.append_log("system", str(unsafe_entry.get("first_warning", "%s へ進むのは危険です。" % location.name)))
		return
	move_player_to_location(location, str(unsafe_entry.get("second_entry_narration", "危険を承知で踏み込んだ。")))
	try_finalize_system_ending(
		str(unsafe_entry.get("ending_id", "")),
		"",
		str(unsafe_entry.get("epilogue", "")),
		str(unsafe_entry.get("reason", "system-forced: warned locked-location intrusion"))
	)


func evaluate_endings_after_turn(
	action_intent_id: String,
	action_mode: String,
	ai_candidate_id: String = "",
	pre_action_inventory: Array = []
) -> void:
	if session.ending_reached or action_mode == "consult" or action_intent_id.is_empty():
		return
	var eligible: Array = []
	for ending_id_value in session.endings.keys():
		var rule = session.endings[ending_id_value]
		if rule.trigger_mode == "action" and get_ending_rejection_reason(rule, action_intent_id, pre_action_inventory).is_empty():
			eligible.append(rule)
	if eligible.is_empty():
		return
	eligible.sort_custom(func(a, b) -> bool: return a.priority > b.priority)
	var selected_rule = null
	for candidate_rule in eligible:
		var source_row := get_ending_source_row(candidate_rule.id)
		var requires_ai_judgment := _to_bool(source_row.get("ai_judgment_required", false))
		if requires_ai_judgment and ai_candidate_id != candidate_rule.id:
			continue
		if not requires_ai_judgment and not ai_candidate_id.is_empty() and ai_candidate_id != candidate_rule.id:
			continue
		selected_rule = candidate_rule
		break
	if selected_rule == null:
		if debug_enabled:
			if ai_candidate_id.is_empty():
				session.append_log("system", "構造条件は満たしましたが、必要なAIエンディング判断がないため確定しませんでした。")
			else:
				session.append_log("system", "AIのエンディング候補 `%s` は構造化条件と一致しないため確定しませんでした。" % ai_candidate_id)
		return
	var ending_text := str(selected_rule.epilogue_guidance).strip_edges()
	if ending_text.is_empty():
		ending_text = str(selected_rule.premise)
	finalize_ending(selected_rule, ending_text, "system-evaluated from validated action intent")


func get_ending_source_row(ending_id: String) -> Dictionary:
	for ending_value in scenario_data.get("endings", []):
		if ending_value is Dictionary and str((ending_value as Dictionary).get("id", "")) == ending_id:
			return ending_value as Dictionary
	return {}


func try_finalize_system_ending(
	ending_id: String,
	action_intent_id: String,
	epilogue: String = "",
	reason: String = ""
) -> bool:
	if session.ending_reached or not session.endings.has(ending_id):
		return false
	var rule = session.endings[ending_id]
	if not get_ending_rejection_reason(rule, action_intent_id).is_empty():
		return false
	finalize_ending(rule, epilogue, reason)
	return true


func get_ending_rejection_reason(rule, action_intent_id: String, pre_action_inventory: Array = []) -> String:
	for flag_id in rule.required_flags:
		if not session.get_flag(flag_id):
			return "必要フラグ `%s` が未成立です。" % flag_id
	for flag_id in rule.forbidden_flags:
		if session.get_flag(flag_id):
			return "禁止フラグ `%s` が成立しています。" % flag_id
	var evidence_inventory: Array = pre_action_inventory if not pre_action_inventory.is_empty() else session.inventory
	for item_id_value in rule.required_item_ids:
		var item_name := get_scenario_item_name(str(item_id_value))
		if not evidence_inventory.has(item_name):
			return "必要所持品 `%s` がありません。" % item_name
	if not str(rule.required_location_id).is_empty() and session.current_location_id != rule.required_location_id:
		return "現在地が `%s` ではありません。" % rule.required_location_id
	if not rule.required_action_intent_ids.is_empty() and not rule.required_action_intent_ids.has(action_intent_id):
		return "今回の行動意図 `%s` は必要意図に一致しません。" % action_intent_id
	return ""


func get_scenario_item_name(item_id: String) -> String:
	for item_value in scenario_data.get("items", []):
		if item_value is Dictionary and str((item_value as Dictionary).get("id", "")) == item_id:
			return str((item_value as Dictionary).get("name", item_id))
	return item_id


func get_state_display_description(state_id: String) -> String:
	var definition := session.state_definitions.get(state_id, {}) as Dictionary
	var description := str(definition.get("description", "")).strip_edges()
	return description if not description.is_empty() else "物語の状況が更新されました"


func finalize_ending(rule, ending_text: String, decision_reason: String) -> void:
	var ending_source := get_ending_source_row(rule.id)
	var ending_state_updates: Variant = ending_source.get("system_state_updates", {})
	if ending_state_updates is Dictionary:
		for state_id_value in (ending_state_updates as Dictionary).keys():
			var state_id := str(state_id_value)
			if not session.flags.has(state_id):
				continue
			var definition := session.state_definitions.get(state_id, {}) as Dictionary
			if str(definition.get("owner", "")) != "system":
				continue
			session.set_flag(state_id, _to_bool((ending_state_updates as Dictionary)[state_id]))
		session.append_log("system", "結末に応じて世界状態を確定しました。")
	session.ending_reached = true
	session.ending_id = rule.id
	session.ending_title = rule.title
	session.ending_description = ending_text if not ending_text.is_empty() else rule.premise
	session.append_log("ending", "%s に到達しました。" % session.ending_title)
	session.append_log("ending", session.ending_description)
	if not decision_reason.is_empty():
		session.add_memory("%sに到達した。" % rule.title)


func _append_optional_system_message(message: String) -> void:
	if not message.strip_edges().is_empty():
		session.append_log("system", message)


func _sanitize_flag_id(raw_id: String) -> String:
	var lowered := raw_id.strip_edges().to_lower()
	var result := ""
	for index in range(lowered.length()):
		var character := lowered.substr(index, 1)
		var code := character.unicode_at(0)
		if (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or character == "_":
			result += character
	return result


func _normalize_action_intent_id(raw_intent_id: String) -> String:
	var intent_id := raw_intent_id.strip_edges().to_lower()
	if intent_id.is_empty():
		return ""
	if session.action_intents.has(intent_id):
		return intent_id
	match intent_id:
		"repair":
			return "ring_bell_three_times_with_herb"
		"destroy":
			return "destroy_seal_core"
		"midnight":
			return "ring_bell_at_midnight"
		"leave":
			return "leave_village_without_solving"
		_:
			return ""


func _to_bool(value: Variant) -> bool:
	if value is bool:
		return value
	if value is int:
		return value != 0
	if value is float:
		return value != 0.0
	if value is String:
		return value.strip_edges().to_lower() in ["true", "1", "yes"]
	return false


func _coerce_confidence(value: Variant) -> float:
	if value is float:
		return clampf(value, 0.0, 1.0)
	if value is int:
		return clampf(float(value), 0.0, 1.0)
	var text := str(value).strip_edges()
	return 0.0 if text.is_empty() else clampf(text.to_float(), 0.0, 1.0)
