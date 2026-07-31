extends SceneTree


# ==========================================================
# エンディング意味判断の検証
# AIの専用行動意図、ending候補、構造条件がすべて一致した時に、
# 各エンディングを取りこぼさないことを確認します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var findings: Array[String] = []

	var seal_scene: Variant = await spawn_scene()
	prepare_seal_repaired_state(seal_scene)
	seal_scene.handle_director_payload(build_payload("ring_bell_three_times_with_herb", "seal_repaired", 1.0), "銀鈴草を供えて鐘を三度鳴らして封印を修復する", "act")
	if seal_scene.session.ending_id != "seal_repaired":
		findings.append("seal_repaired が専用行動意図と構造条件でも確定しません。")
	if seal_scene.session.get_flag("village_exit_blocked_by_fog"):
		findings.append("封印修復後も霧による街道封鎖が残っています。")
	if seal_scene.session.ending_description.length() < 200:
		findings.append("封印修復エンドの描写量が不足しています。")
	await destroy_scene(seal_scene)

	var destroy_scene_instance: Variant = await spawn_scene()
	prepare_monster_defeated_state(destroy_scene_instance)
	destroy_scene_instance.handle_director_payload(build_payload("destroy_seal_core", "monster_defeated", 1.0), "封印の核を破壊する", "act")
	if destroy_scene_instance.session.ending_id != "monster_defeated":
		findings.append("monster_defeated が専用行動意図と構造条件でも確定しません。")
	if destroy_scene_instance.session.get_flag("village_exit_blocked_by_fog"):
		findings.append("魔物討伐後も霧による街道封鎖が残っています。")
	await destroy_scene(destroy_scene_instance)

	var release_scene: Variant = await spawn_scene()
	prepare_monster_released_state(release_scene)
	release_scene.handle_director_payload(build_payload("ring_bell_at_midnight", "monster_released", 1.0), "真夜中に鐘を鳴らす", "act")
	if release_scene.session.ending_id != "monster_released":
		findings.append("monster_released が専用行動意図と構造条件でも確定しません。")
	if not release_scene.session.get_flag("village_exit_blocked_by_fog"):
		findings.append("怪異解放後に霧の街道封鎖が解除されています。")
	await destroy_scene(release_scene)

	var leave_scene: Variant = await spawn_scene()
	prepare_left_village_state(leave_scene)
	leave_scene.handle_director_payload(build_payload("leave_village_without_solving", "left_village", 1.0), "灰鐘村から離れて去る", "act")
	if leave_scene.session.ending_id != "left_village":
		findings.append("left_village が専用行動意図と構造条件でも確定しません。")
	if leave_scene.session.ending_description.length() < 200:
		findings.append("撤退エンドが後味の悪い結末を描くには短すぎます。")
	await destroy_scene(leave_scene)

	if findings.is_empty():
		print("ENDING_DROPOUTS_NONE")
		quit(0)
		return

	for finding in findings:
		print("ENDING_DROPOUT_FINDING: %s" % finding)

	print("ENDING_DROPOUT_CHECK_DONE")
	quit(1)


func spawn_scene():
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func destroy_scene(scene: Node) -> void:
	if scene == null:
		return
	scene.queue_free()
	await process_frame


func build_payload(intent_id: String, candidate_id: String, confidence: float) -> Dictionary:
	return {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "narrator", "text": ""},
		"narration": "",
		"state_updates": {"summary": "", "flags": [], "inventory_add": [], "inventory_remove": [], "memory_log_add": [], "selected_character_id": "", "requested_location_id": "", "location_updates": []},
		"world_updates": {"characters_add": [], "facts_add": []},
		"action_interpretation": {
			"intent_id": intent_id,
			"confidence": 1.0,
			"reason": "debug"
		},
		"ending_judgment": {
			"candidate_id": candidate_id,
			"confidence": confidence,
			"reason": "",
			"epilogue": ""
		}
	}


func prepare_seal_repaired_state(scene) -> void:
	scene.session.current_location_id = "old_bell_tower_ruins"
	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("learned_ritual", true)
	scene.session.set_flag("obtained_silver_bell_herb", true)
	scene.session.set_flag("entered_bell_tower", true)
	scene.session.inventory.append("銀鈴草")


func prepare_monster_defeated_state(scene) -> void:
	scene.session.current_location_id = "old_bell_tower_ruins"
	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("investigated_forest_entrance", true)
	scene.session.set_flag("found_haru_record", true)
	scene.session.set_flag("found_old_map", true)
	scene.session.set_flag("found_offering_altar", true)
	scene.session.set_flag("entered_bell_tower", true)


func prepare_monster_released_state(scene) -> void:
	scene.session.current_location_id = "old_bell_tower_ruins"
	scene.session.set_flag("entered_bell_tower", true)
	scene.session.set_flag("is_midnight", true)


func prepare_left_village_state(scene) -> void:
	scene.session.current_location_id = "forest_entrance"
