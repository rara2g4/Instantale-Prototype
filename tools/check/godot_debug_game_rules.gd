extends SceneTree


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const RULES_PATH := "res://scripts/domain/GameRules.gd"

var findings: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	expect_true(scene.game_rules != null, "ゲームルール層が初期化されていません。")
	if scene.game_rules != null:
		expect_equal(
			str(scene.game_rules.get_script().resource_path),
			RULES_PATH,
			"rules resource path"
		)
		test_formal_flag_ownership(scene)
		test_inventory_consistency(scene)
		test_formal_movement(scene)
		test_layer_boundary_source()

	scene.queue_free()
	await process_frame
	finish()


func test_formal_flag_ownership(scene) -> void:
	scene.game_rules.apply_flag_updates([{
		"id": "bell_incident_known",
		"value": true,
		"reason": "game-rules-test"
	}])
	expect_true(scene.session.get_flag("bell_incident_known"), "通常の正式フラグを更新できません。")

	scene.game_rules.apply_flag_updates([{
		"id": "is_midnight",
		"value": true,
		"reason": "direct update must be rejected"
	}])
	expect_true(not scene.session.get_flag("is_midnight"), "system-ownedフラグを直接更新できてしまいます。")


func test_inventory_consistency(scene) -> void:
	scene.session.set_flag("found_old_map", true)
	scene.game_rules.sync_inventory_state_links()
	expect_true(scene.session.inventory_has("古い地図"), "状態と正式所持品を同期できません。")


func test_formal_movement(scene) -> void:
	var moved: bool = scene.game_rules.process_requested_movement(
		"inn",
		"move_to_location",
		"move",
		"宿屋へ移動する",
		false
	)
	expect_true(moved, "接続済みの正式場所へ移動できません。")
	expect_equal(scene.session.current_location_id, "inn", "current location")


func test_layer_boundary_source() -> void:
	var rules_source := FileAccess.get_file_as_string(RULES_PATH)
	for forbidden in ["get_node(", "HTTPRequest", "show_status(", "refresh_all("]:
		expect_true(
			not rules_source.contains(forbidden),
			"ゲームルール層がUI/API依存 `%s` を持っています。" % forbidden
		)
	var main_source := FileAccess.get_file_as_string("res://scripts/Main.gd")
	expect_true(
		main_source.contains("game_rules.apply_validated_turn_decision"),
		"Main.gdが正式TurnDecision反映をゲームルール層へ委譲していません。"
	)
	expect_true(
		main_source.contains("game_rules.apply_flag_updates"),
		"Main.gdの互換入口がゲームルール層へ委譲していません。"
	)


func expect_true(value: bool, message: String) -> void:
	if not value:
		findings.append(message)


func expect_equal(actual: Variant, expected: Variant, label: String) -> void:
	if actual != expected:
		findings.append("%s: expected=%s actual=%s" % [label, expected, actual])


func finish() -> void:
	if findings.is_empty():
		print("GAME_RULES_LAYER_PASS")
		quit(0)
		return
	for finding in findings:
		push_error(finding)
	print("GAME_RULES_LAYER_FAIL count=%s" % findings.size())
	quit(1)
