extends Control

@onready var hp_label: Label = %HPLabel
@onready var gold_label: Label = %GoldLabel
@onready var location_label: Label = %LocationLabel
@onready var inventory_label: Label = %InventoryLabel
@onready var player_stats_label: Label = %PlayerStatsLabel
@onready var current_enemy_label: Label = %CurrentEnemyLabel
@onready var player_status_label: Label = %PlayerStatusLabel
@onready var area_alert_label: Label = %AreaAlertLabel
@onready var village_reputation_label: Label = %VillageReputationLabel
@onready var encounter_label: Label = %EncounterLabel
@onready var game_clear_status_label: Label = %GameClearStatusLabel
@onready var scene_backdrop: ColorRect = %SceneBackdrop
@onready var background_texture_rect: TextureRect = %BackgroundTextureRect
@onready var speaker_texture_rect: TextureRect = %SpeakerTextureRect
@onready var enemy_texture_rect: TextureRect = %EnemyTextureRect
@onready var enemy_panel: PanelContainer = %EnemyPanel
@onready var enemy_display_label: Label = %EnemyDisplayLabel
@onready var scene_message_label: Label = %SceneMessageLabel
@onready var scene_overlay_label: Label = %SceneOverlayLabel
@onready var game_clear_panel: PanelContainer = %GameClearPanel
@onready var game_clear_label: Label = %GameClearLabel
@onready var debug_rules_panel: PanelContainer = %DebugRulesPanel
@onready var debug_rules_text: Label = %DebugRulesText
@onready var log_view: RichTextLabel = %LogView
@onready var choices_panel: PanelContainer = %ChoicesPanel
@onready var choices_container: BoxContainer = %ChoicesContainer
@onready var input_line: LineEdit = %InputLine
@onready var send_button: Button = %SendButton
@onready var save_button: Button = %SaveButton
@onready var load_button: Button = %LoadButton

var ai_client: AIClient = AIClient.new()
var save_manager: SaveManager = SaveManager.new()
var is_waiting_for_ai: bool = false
var next_ai_request_id: int = 0
var active_ai_request_id: int = 0

const RETRO_WHITE: Color = Color(1.0, 1.0, 1.0)
const RETRO_YELLOW: Color = Color(1.0, 1.0, 0.66)
const RETRO_RED: Color = Color(1.0, 0.36, 0.28)
const RETRO_GRAY: Color = Color(0.62, 0.62, 0.62)


func _ready() -> void:
	GameState.changed.connect(_refresh_state_labels)
	input_line.text_submitted.connect(_on_input_submitted)
	send_button.pressed.connect(_on_send_button_pressed)
	save_button.pressed.connect(_on_save_button_pressed)
	load_button.pressed.connect(_on_load_button_pressed)

	_refresh_state_labels()
	_update_debug_location_rule({})
	_update_choice_buttons([])
	_append_log("System", "コマンドを入力してください。例: 森へ進む / 宝箱を調べる / 休む / 戦う")
	input_line.grab_focus()


func _on_input_submitted(_text: String) -> void:
	_submit_player_input()


func _on_send_button_pressed() -> void:
	_submit_player_input()


func _on_save_button_pressed() -> void:
	var error: Error = save_manager.save_game(GameState.to_dict())
	if error == OK:
		_append_log("System", "JSONファイルへセーブしました: %s" % SaveManager.SAVE_PATH)
	else:
		_append_log("System", "セーブに失敗しました。Error: %s" % error)


func _on_load_button_pressed() -> void:
	var result: Dictionary = save_manager.load_game()
	if bool(result.get("ok", false)):
		var loaded_data: Variant = result.get("data", {})
		if loaded_data is Dictionary:
			var state_data: Dictionary = loaded_data as Dictionary
			GameState.load_from_dict(state_data)
			_append_log("System", "JSONファイルからロードしました: %s" % SaveManager.SAVE_PATH)
		else:
			_append_log("System", "ロードデータの形式が正しくありません。")
	else:
		_append_log("System", str(result.get("error", "ロードに失敗しました。")))


func _submit_player_input() -> void:
	if is_waiting_for_ai:
		_append_log("System", "AI応答待ちです。")
		return

	if GameState.game_clear:
		input_line.clear()
		_update_choice_buttons([])
		_append_log("System", "物語は完結しました。魔王は倒れ、試作版の冒険はここで終了です。")
		return

	var player_text: String = input_line.text.strip_edges()
	if player_text.is_empty():
		return

	input_line.clear()
	_append_log("You", player_text)

	_set_input_enabled(false)
	next_ai_request_id += 1
	active_ai_request_id = next_ai_request_id
	var request_id: int = active_ai_request_id
	var http_request: HTTPRequest = _create_ai_request_node(request_id)
	var error: Error = ai_client.request_action(http_request, player_text, GameState.to_dict())
	if error != OK:
		http_request.queue_free()
		active_ai_request_id = 0
		_set_input_enabled(true)
		_append_log("System", AIClient.start_error_message(error))
		return

	_append_log("System", "AIが考え中...")


func _create_ai_request_node(request_id: int) -> HTTPRequest:
	var http_request: HTTPRequest = HTTPRequest.new()
	http_request.name = "AIRequest_%s" % request_id
	add_child(http_request)
	http_request.request_completed.connect(_on_ai_request_completed.bind(request_id, http_request))
	return http_request


func _on_ai_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	request_id: int,
	http_request: HTTPRequest
) -> void:
	if is_instance_valid(http_request):
		http_request.queue_free()

	if request_id != active_ai_request_id:
		return

	active_ai_request_id = 0
	_set_input_enabled(true)
	var error_message: String = AIClient.response_error_message(result, response_code)
	if not error_message.is_empty():
		_append_log("System", error_message)
		return

	var ai_json: String = body.get_string_from_utf8()
	var ai_response: Dictionary = _parse_ai_json(ai_json)
	if ai_response.is_empty():
		_append_log("System", "AI応答JSONの解析に失敗しました。")
		return

	_append_log("AI", str(ai_response.get("narration", "何も起きなかった。")))
	_update_debug_location_rule(ai_response.get("debug_location_rule", {}))
	_update_choice_buttons(ai_response.get("choices", []))
	var state_delta: String = _describe_state_delta(ai_response, GameState.location)
	GameState.apply_ai_response(ai_response)
	_append_log("State", state_delta)
	if GameState.game_clear:
		_update_choice_buttons([])
		_append_log("System", "ゲームクリア：魔王は倒れ、物語は完結しました。")


func _set_input_enabled(enabled: bool) -> void:
	is_waiting_for_ai = not enabled
	var can_send: bool = enabled and not GameState.game_clear
	input_line.editable = can_send
	send_button.disabled = not can_send
	_set_choice_buttons_enabled(can_send)
	if can_send:
		input_line.grab_focus()


func _parse_ai_json(ai_json: String) -> Dictionary:
	# 実APIではここにスキーマ検証を追加すると、壊れたJSONからゲームを守れます。
	var parsed: Variant = JSON.parse_string(ai_json)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}

	var response: Dictionary = parsed as Dictionary
	return response


func _refresh_state_labels() -> void:
	hp_label.text = "HP: %s / %s" % [
		GameState.hp,
		int(GameState.player_stats.get("max_hp", GameState.hp)),
	]
	gold_label.text = "GOLD: %s" % GameState.gold
	location_label.text = "LOC: %s" % GameState.location
	inventory_label.text = "ITEM: %s" % _inventory_text()
	player_stats_label.text = "ATK/DEF/SPD: %s / %s / %s" % [
		int(GameState.player_stats.get("attack", 0)),
		int(GameState.player_stats.get("defense", 0)),
		int(GameState.player_stats.get("speed", 0)),
	]
	current_enemy_label.text = "ENEMY: %s" % _current_enemy_text()
	encounter_label.text = "ENCOUNTER: %s" % _encounter_text()
	player_status_label.text = "STATUS: %s" % _player_status_label(GameState.player_status)
	area_alert_label.text = "ALERT: %s" % _area_alert_label(GameState.area_alert_state)
	village_reputation_label.text = "REP: %s" % GameState.village_reputation
	game_clear_status_label.text = "CLEAR: YES" if GameState.game_clear else "CLEAR: NO"
	_update_scene_display()
	_update_enemy_display()
	_update_special_state_display()
	_apply_state_colors()
	if not is_waiting_for_ai:
		input_line.editable = not GameState.game_clear
		send_button.disabled = GameState.game_clear
		_set_choice_buttons_enabled(not GameState.game_clear)


func _inventory_text() -> String:
	if GameState.inventory.is_empty():
		return "なし"

	var names: PackedStringArray = PackedStringArray()
	for item in GameState.inventory:
		names.append(item)
	return ", ".join(names)


func _current_enemy_text() -> String:
	if GameState.current_enemy.is_empty():
		if GameState.encounter_state.is_empty():
			return "なし"
		var encounter_enemy_name: String = str(GameState.encounter_state.get("enemy_name", "敵"))
		return "気配: %s" % encounter_enemy_name

	var enemy_name: String = str(GameState.current_enemy.get("name", "敵"))
	var enemy_hp: int = int(GameState.current_enemy.get("hp", 0))
	var enemy_max_hp: int = int(GameState.current_enemy.get("max_hp", enemy_hp))
	return "%s HP %s/%s" % [enemy_name, enemy_hp, enemy_max_hp]


func _encounter_text() -> String:
	if GameState.encounter_state.is_empty():
		return "なし"

	var encounter_enemy_name: String = str(GameState.encounter_state.get("enemy_name", "敵"))
	var encounter_state: String = str(GameState.encounter_state.get("state", "detected"))
	return "%s / %s" % [encounter_enemy_name, encounter_state]


func _update_scene_display() -> void:
	var scene_color: Color = Color(0.031, 0.078, 0.157)
	var scene_title: String = "%s 背景" % GameState.location
	var scene_message: String = "SCENE"

	match GameState.location:
		"はじまりの村":
			scene_color = Color(0.035, 0.118, 0.18)
			scene_title = "はじまりの村 背景"
			scene_message = "VILLAGE"
		"霧の森":
			scene_color = Color(0.024, 0.102, 0.071)
			scene_title = "霧の森 背景"
			scene_message = "MIST FOREST"
		"古い洞窟":
			scene_color = Color(0.055, 0.047, 0.071)
			scene_title = "古い洞窟 背景"
			scene_message = "OLD CAVE"
		"魔王城":
			scene_color = Color(0.086, 0.024, 0.078)
			scene_title = "魔王城 背景"
			scene_message = "DEMON CASTLE"

	if GameState.game_clear:
		scene_color = Color(0.02, 0.02, 0.02)
		scene_title = "GAME CLEAR"
		scene_message = "ENDING"
	elif GameState.player_status.strip_edges().to_lower() == "dead":
		scene_color = Color(0.02, 0.02, 0.02)
		scene_title = "YOU ARE DEAD"
		scene_message = "DEAD"

	scene_backdrop.color = scene_color
	scene_overlay_label.text = scene_title
	scene_message_label.text = scene_message
	background_texture_rect.visible = background_texture_rect.texture != null


func _update_enemy_display() -> void:
	speaker_texture_rect.visible = false
	enemy_texture_rect.visible = enemy_texture_rect.texture != null and not GameState.current_enemy.is_empty()

	if not GameState.current_enemy.is_empty():
		var enemy_name: String = str(GameState.current_enemy.get("name", "敵"))
		var enemy_hp: int = int(GameState.current_enemy.get("hp", 0))
		var enemy_max_hp: int = int(GameState.current_enemy.get("max_hp", enemy_hp))
		enemy_display_label.text = "%s\nHP %s / %s" % [enemy_name, enemy_hp, enemy_max_hp]
		enemy_display_label.add_theme_color_override("font_color", RETRO_YELLOW)
		enemy_panel.visible = true
		return

	if not GameState.encounter_state.is_empty():
		var encounter_enemy_name: String = str(GameState.encounter_state.get("enemy_name", "敵"))
		enemy_display_label.text = "気配\n%s" % encounter_enemy_name
		enemy_display_label.add_theme_color_override("font_color", RETRO_GRAY)
		enemy_panel.visible = true
		return

	enemy_panel.visible = false


func _update_special_state_display() -> void:
	game_clear_panel.visible = GameState.game_clear
	game_clear_label.visible = GameState.game_clear
	if GameState.game_clear:
		game_clear_label.text = "GAME CLEAR\n魔王は倒れ、物語は完結した。"


func _apply_state_colors() -> void:
	var status: String = GameState.player_status.strip_edges().to_lower()
	var status_color: Color = RETRO_WHITE
	match status:
		"combat", "hostile":
			status_color = RETRO_YELLOW
		"imprisoned", "fugitive", "dead":
			status_color = RETRO_RED
	player_status_label.add_theme_color_override("font_color", status_color)

	var alert: String = GameState.area_alert_state.strip_edges().to_lower()
	var alert_color: Color = RETRO_WHITE
	match alert:
		"suspicious":
			alert_color = RETRO_YELLOW
		"hostile":
			alert_color = RETRO_RED
	area_alert_label.add_theme_color_override("font_color", alert_color)

	var enemy_color: Color = RETRO_WHITE
	if not GameState.current_enemy.is_empty():
		enemy_color = RETRO_YELLOW
	elif not GameState.encounter_state.is_empty():
		enemy_color = RETRO_GRAY
	current_enemy_label.add_theme_color_override("font_color", enemy_color)
	encounter_label.add_theme_color_override("font_color", RETRO_GRAY if GameState.encounter_state.is_empty() else RETRO_YELLOW)
	game_clear_status_label.add_theme_color_override("font_color", RETRO_YELLOW if GameState.game_clear else RETRO_GRAY)


func _describe_state_delta(response: Dictionary, current_location: String) -> String:
	var parts: PackedStringArray = PackedStringArray()
	var hp_change: int = int(response.get("hp_change", 0))
	var gold_change: int = int(response.get("gold_change", 0))
	var items_add: Variant = response.get("items_add", [])
	var next_location: String = str(response.get("location", ""))
	var status_updates: Variant = response.get("status_updates", {})
	var has_current_enemy_update: bool = response.has("current_enemy")
	var current_enemy_value: Variant = response.get("current_enemy", null)
	var has_encounter_update: bool = response.has("encounter_state")
	var encounter_value: Variant = response.get("encounter_state", null)
	var has_game_clear_update: bool = response.has("game_clear")
	var game_clear_value: Variant = response.get("game_clear", false)

	if hp_change != 0:
		parts.append("HP %s" % _signed_number(hp_change))
	if gold_change != 0:
		parts.append("Gold %s" % _signed_number(gold_change))
	if items_add is Array:
		var item_list: Array = items_add as Array
		var item_names: PackedStringArray = PackedStringArray()
		for item in item_list:
			item_names.append(str(item))
		if not item_names.is_empty():
			parts.append("入手: %s" % ", ".join(item_names))
	if not next_location.is_empty() and next_location != current_location:
		parts.append("Location: %s" % next_location)
	if status_updates is Dictionary:
		var updates: Dictionary = status_updates as Dictionary
		_append_status_delta_parts(parts, updates)
	if has_current_enemy_update:
		if typeof(current_enemy_value) == TYPE_NIL and GameState.current_enemy.is_empty() == false:
			parts.append("戦闘終了")
		elif current_enemy_value is Dictionary:
			var enemy_data: Dictionary = current_enemy_value as Dictionary
			var enemy_name: String = str(enemy_data.get("name", "敵"))
			var enemy_hp: int = int(enemy_data.get("hp", 0))
			var enemy_max_hp: int = int(enemy_data.get("max_hp", enemy_hp))
			parts.append("敵: %s HP %s/%s" % [enemy_name, enemy_hp, enemy_max_hp])
	if has_encounter_update:
		if (
			typeof(encounter_value) == TYPE_NIL
			and not (current_enemy_value is Dictionary)
			and GameState.encounter_state.is_empty() == false
		):
			parts.append("気配なし")
		elif encounter_value is Dictionary:
			var encounter_data: Dictionary = encounter_value as Dictionary
			var encounter_enemy_name: String = str(encounter_data.get("enemy_name", "敵"))
			parts.append("気配: %s" % encounter_enemy_name)
	if has_game_clear_update and _variant_bool(game_clear_value, false) and not GameState.game_clear:
		parts.append("ゲームクリア")

	return "状態変化なし" if parts.is_empty() else " / ".join(parts)


func _append_status_delta_parts(parts: PackedStringArray, updates: Dictionary) -> void:
	var player_status_value: Variant = updates.get("player_status", null)
	if typeof(player_status_value) != TYPE_NIL:
		var next_player_status: String = str(player_status_value).strip_edges()
		if not next_player_status.is_empty() and next_player_status != GameState.player_status:
			parts.append("状態: %s" % _player_status_label(next_player_status))

	var area_alert_value: Variant = updates.get("area_alert_state", null)
	if typeof(area_alert_value) != TYPE_NIL:
		var next_area_alert_state: String = str(area_alert_value).strip_edges()
		if not next_area_alert_state.is_empty() and next_area_alert_state != GameState.area_alert_state:
			parts.append("警戒: %s" % _area_alert_label(next_area_alert_state))

	var reputation_value: Variant = updates.get("village_reputation", null)
	if typeof(reputation_value) != TYPE_NIL:
		var next_reputation: int = int(reputation_value)
		if next_reputation != GameState.village_reputation:
			parts.append("評判: %s" % next_reputation)
		return

	var reputation_change_value: Variant = updates.get("village_reputation_change", 0)
	if typeof(reputation_change_value) != TYPE_NIL:
		var reputation_change: int = int(reputation_change_value)
		if reputation_change != 0:
			parts.append("評判 %s" % _signed_number(reputation_change))


func _player_status_label(status: String) -> String:
	match status.strip_edges().to_lower():
		"normal":
			return "通常"
		"hostile":
			return "敵対中"
		"restrained":
			return "拘束中"
		"imprisoned":
			return "投獄中"
		"fugitive":
			return "逃亡中"
		"combat":
			return "戦闘中"
		"dead":
			return "死亡"
		_:
			return status


func _area_alert_label(alert_state: String) -> String:
	match alert_state.strip_edges().to_lower():
		"calm":
			return "平穏"
		"suspicious":
			return "警戒中"
		"hostile":
			return "敵対中"
		_:
			return alert_state


func _signed_number(value: int) -> String:
	return "+%s" % value if value > 0 else str(value)


func _update_debug_location_rule(rule_value: Variant) -> void:
	if not rule_value is Dictionary:
		_clear_debug_location_rule()
		return

	var rule: Dictionary = rule_value as Dictionary
	if rule.is_empty():
		_clear_debug_location_rule()
		return

	var location: String = str(rule.get("location", "")).strip_edges()
	var danger_level: String = str(rule.get("danger_level", "")).strip_edges()
	var allowed_topics: String = _debug_list_text(rule.get("allowed_topics", []))
	var possible_events: String = _debug_list_text(rule.get("possible_events", []))
	if location.is_empty() and danger_level.is_empty() and allowed_topics.is_empty() and possible_events.is_empty():
		_clear_debug_location_rule()
		return

	var lines: PackedStringArray = PackedStringArray()
	lines.append("現在地: %s" % _debug_value_or_empty(location))
	lines.append("危険度: %s" % _debug_value_or_empty(danger_level))
	lines.append("許可トピック: %s" % _debug_value_or_empty(allowed_topics))
	lines.append("起こり得る出来事: %s" % _debug_value_or_empty(possible_events))
	debug_rules_text.text = "\n".join(lines)
	debug_rules_panel.visible = true


func _clear_debug_location_rule() -> void:
	debug_rules_text.text = ""
	debug_rules_panel.visible = false


func _debug_list_text(value: Variant) -> String:
	if not value is Array:
		return ""

	var values: Array = value as Array
	var names: PackedStringArray = PackedStringArray()
	for item in values:
		var text: String = str(item).strip_edges()
		if not text.is_empty():
			names.append(text)
	return ", ".join(names)


func _debug_value_or_empty(value: String) -> String:
	return "なし" if value.is_empty() else value


func _variant_bool(value: Variant, fallback: bool) -> bool:
	match typeof(value):
		TYPE_BOOL:
			return bool(value)
		TYPE_INT:
			return int(value) != 0
		TYPE_FLOAT:
			return int(value) != 0
		TYPE_STRING:
			var text: String = str(value).strip_edges().to_lower()
			if text == "true":
				return true
			if text == "false":
				return false
			return fallback
		_:
			return fallback


func _update_choice_buttons(choices_value: Variant) -> void:
	_clear_choice_buttons()
	if not choices_value is Array:
		return

	var choices: Array = choices_value as Array
	if choices.is_empty():
		return

	var added_count: int = 0
	for choice in choices:
		var choice_text: String = str(choice).strip_edges()
		if choice_text.is_empty():
			continue
		var button: Button = Button.new()
		button.text = "▶ %s" % choice_text
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.clip_text = false
		button.custom_minimum_size = Vector2(0, 40)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_on_choice_button_pressed.bind(choice_text))
		choices_container.add_child(button)
		added_count += 1

	choices_panel.visible = added_count > 0


func _clear_choice_buttons() -> void:
	for child in choices_container.get_children():
		choices_container.remove_child(child)
		child.queue_free()
	choices_panel.visible = false


func _set_choice_buttons_enabled(enabled: bool) -> void:
	for child in choices_container.get_children():
		if child is Button:
			var button: Button = child as Button
			button.disabled = not enabled


func _on_choice_button_pressed(choice_text: String) -> void:
	input_line.text = choice_text
	input_line.caret_column = input_line.text.length()
	input_line.grab_focus()


func _append_log(speaker: String, message: String) -> void:
	log_view.append_text("%s> %s\n" % [_speaker_label(speaker), message])
	log_view.scroll_to_line(max(0, log_view.get_line_count() - 1))


func _speaker_label(speaker: String) -> String:
	match speaker:
		"You":
			return "YOU"
		"AI":
			return "GM"
		"System":
			return "SYS"
		"State":
			return "STATE"
		_:
			return speaker.to_upper()
