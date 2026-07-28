extends SceneTree


# ==========================================================
# 準備不足の鐘楼進入検証
# 1回目は警告だけで止まり、
# 2回目で system-owned の幻惑エンドへ入ることを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("investigated_forest_entrance", true)
	scene.session.set_flag("found_old_map", true)
	scene.sync_old_bell_tower_access()

	scene.process_requested_movement("old_bell_tower_ruins", "", "move", "古い鐘楼跡へ移動する")

	print("UNPREPARED_WARNING_NOTE: ending_reached=%s" % scene.session.ending_reached)
	print("UNPREPARED_WARNING_NOTE: current_location=%s" % scene.session.current_location_id)
	print("UNPREPARED_WARNING_NOTE: warning_shown=%s" % scene.session.bell_tower_warning_shown)

	if scene.session.ending_reached:
		push_error("UNPREPARED_WARNING_FAIL: first attempt should not finalize ending")
		quit(1)
		return

	if scene.session.current_location_id == "old_bell_tower_ruins":
		push_error("UNPREPARED_WARNING_FAIL: first attempt should not move to bell tower")
		quit(1)
		return

	if not scene.session.bell_tower_warning_shown:
		push_error("UNPREPARED_WARNING_FAIL: warning flag was not recorded")
		quit(1)
		return

	scene.process_requested_movement("old_bell_tower_ruins", "", "move", "危険でも古い鐘楼跡へ移動する")

	print("UNPREPARED_ENDING_NOTE: ending_reached=%s" % scene.session.ending_reached)
	print("UNPREPARED_ENDING_NOTE: ending_id=%s" % scene.session.ending_id)
	print("UNPREPARED_ENDING_NOTE: current_location=%s" % scene.session.current_location_id)

	if not scene.session.ending_reached:
		push_error("UNPREPARED_ENDING_FAIL: ending was not finalized")
		quit(1)
		return

	if scene.session.ending_id != "lost_in_illusion":
		push_error("UNPREPARED_ENDING_FAIL: expected lost_in_illusion, got %s" % scene.session.ending_id)
		quit(1)
		return

	print("UNPREPARED_ENDING_PASS")
	quit(0)
