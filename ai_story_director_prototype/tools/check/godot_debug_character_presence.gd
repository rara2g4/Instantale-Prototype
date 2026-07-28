extends SceneTree


# ==========================================================
# キャラクター所在検証スクリプト
# 「移動後にその場にいない相手が残らないか」を確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	var initial_selected: String = scene.session.selected_character_id
	print("CHARACTER_PRESENCE_NOTE: initial_selected=%s" % initial_selected)

	var forest: Variant = scene.session.locations["forest_entrance"]
	scene.move_player_to_location(forest)

	var after_move_selected: String = scene.session.selected_character_id
	print("CHARACTER_PRESENCE_NOTE: after_move_selected=%s" % after_move_selected)

	if after_move_selected == "mina":
		push_error("CHARACTER_PRESENCE_FAIL: moved to forest_entrance but mina remained selected")
		quit(1)
		return

	scene.apply_selected_character_update("mina")
	if scene.session.selected_character_id == "mina":
		push_error("CHARACTER_PRESENCE_FAIL: absent mina was accepted as selected_character_id")
		quit(1)
		return

	print("CHARACTER_PRESENCE_PASS")
	quit(0)
