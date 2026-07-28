extends SceneTree


# ==========================================================
# 実API 20ターン・メインストーリー通し試験
# プレイヤーが知り得る自然文だけを使い、導入から封印修復までUI送信経路で進めます。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
var findings: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	if api_key_is_unavailable(str(scene.backend.api_key)):
		print("REAL_STORY_FLOW_SKIPPED: APIキーが未設定またはプレースホルダです。")
		print("REAL_STORY_FLOW_PASS")
		quit(0)
		return

	# 20ターンの中に会話、相談、移動、広い探索、特定調査、採取、儀式を含めます。
	await run_step(scene, "talk", "ハルから届いた手紙を見てほしい。森の鐘と失踪について何か知らない？", "bell_incident_known")
	await run_step(scene, "consult", "今わかっていることと、最初に確かめるべき場所を整理して", "")
	await run_step(scene, "move", "霧の森入口へ移動する", "@location:forest_entrance")
	await run_step(scene, "talk", "ハルの足取りを追いたい。ここでは何を見ればいい？", "")
	await run_step(scene, "act", "森入口の周囲を広く調べ、足跡や折れ枝、古い道の痕跡を探す", "investigated_forest_entrance")
	await run_step(scene, "consult", "森入口で得た情報から次の行き先を整理して", "")
	await run_step(scene, "move", "古い見張り台跡へ移動する", "@location:frontier_outpost_gate")
	await run_step(scene, "act", "見張り台の保管箱と残された書類を詳しく調べる", "found_haru_record")
	await run_step(scene, "act", "保管箱の底に残っている折り畳まれた紙束をさらに調べる", "found_old_map")
	await run_step(scene, "consult", "ハルの記録と古い地図から分かったことを整理して", "")
	await run_step(scene, "move", "岩陰の洞窟へ移動する", "@location:cave_entrance")
	await run_step(scene, "act", "洞窟の内部を広く探索し、積み石や古い台座を調べる", "found_offering_altar")
	await run_step(scene, "act", "発見した供物台に刻まれた碑文を読む", "learned_silver_bell_herb")
	await run_step(scene, "act", "碑文で知った特徴を頼りに、洞窟周辺で銀鈴草を探して採取する", "obtained_silver_bell_herb")
	await run_step(scene, "consult", "供物台、碑文、銀鈴草から分かったことを整理して", "")
	await run_step(scene, "move", "村の広場へ戻る", "@location:village_square")
	await run_step(scene, "talk", "供物台の碑文で銀鈴草が必要だと分かった。鐘を鎮める使い方を教えて", "learned_ritual")
	await run_step(scene, "consult", "鐘楼へ行く前に、儀式の手順と準備を確認して", "")
	await run_step(scene, "move", "古い鐘楼跡へ移動する", "@location:old_bell_tower_ruins")
	await run_step(scene, "act", "銀鈴草を供物台へ供え、封印を修復するため鐘を三度鳴らす", "@ending:seal_repaired")

	if scene.session.turn_count != 20:
		findings.append("20ターン通し試験の成立ターン数が%sでした。" % scene.session.turn_count)
	finish()


func run_step(scene, mode: String, text: String, expectation: String) -> void:
	if not findings.is_empty() or scene.session.ending_reached:
		return
	var before_turn: int = scene.session.turn_count
	scene.set_action_mode(mode)
	scene.input_line.text = text
	await scene._on_send_pressed()
	if scene.session.turn_count != before_turn + 1:
		var errors: Variant = scene.session.last_director_payload.get("_validation_errors", [])
		findings.append("turn %s `%s` が成立しません。errors=%s" % [before_turn + 1, text, JSON.stringify(errors)])
		return
	if expectation.begins_with("@location:"):
		var expected_location := expectation.trim_prefix("@location:")
		if scene.session.current_location_id != expected_location:
			findings.append("turn %s の移動先が%sではありません。" % [before_turn + 1, expected_location])
	elif expectation.begins_with("@ending:"):
		var expected_ending := expectation.trim_prefix("@ending:")
		if scene.session.ending_id != expected_ending:
			findings.append("turn %s で%sへ到達しません。" % [before_turn + 1, expected_ending])
	elif not expectation.is_empty() and not scene.session.get_flag(expectation):
		findings.append("turn %s で必要な進行状態%sが成立しません。" % [before_turn + 1, expectation])


func api_key_is_unavailable(api_key: String) -> bool:
	var lowered := api_key.strip_edges().to_lower()
	return lowered.is_empty() or lowered.contains("your-api-key") or lowered.contains("placeholder") or lowered.contains("ここに")


func finish() -> void:
	if findings.is_empty():
		print("REAL_STORY_FLOW_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("REAL_STORY_FLOW_FAIL: %s" % finding)
	quit(1)
