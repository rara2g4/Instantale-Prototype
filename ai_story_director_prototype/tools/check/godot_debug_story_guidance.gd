extends SceneTree


# ==========================================================
# 導入・場所描写・会話導線・段階解放の統合回帰テスト
# 今回追加した「初見でも次の手掛かりへ進める流れ」を、APIを使わず検証します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")
const CONTEXT_SELECTOR := preload("res://scripts/ContextSelector.gd")
var findings: Array[String] = []


func _init() -> void:
	# SceneTreeの初期化中に直接シーンを作るとready前になるため、次フレームへ処理を送ります。
	call_deferred("_run")


func _run() -> void:
	# 各検査は同じシーンを使わず、状態の持ち越しによる見落としを防ぎます。
	await test_opening_and_fixed_location_information()
	await test_guidance_changes_with_story_progress()
	await test_staged_location_unlocks()
	await test_watchtower_to_cave_route()
	await test_first_visit_and_revisit_narration()

	if findings.is_empty():
		print("STORY_GUIDANCE_PASS")
		quit(0)
		return
	for finding in findings:
		push_error("STORY_GUIDANCE_FAIL: %s" % finding)
	quit(1)


# ----------------------------------------------------------
# 導入に事件へ関わる理由があり、各場所に固定の視覚情報があるか確認します。
# ----------------------------------------------------------
func test_opening_and_fixed_location_information() -> void:
	var scene = await spawn_scene()
	var prologue := str(scene.scenario_data.get("scenario", {}).get("prologue", ""))
	for required_word in ["ハル", "手紙", "行方", "街道", "霧"]:
		if not prologue.contains(required_word):
			findings.append("プロローグに導入要素 `%s` がありません。" % required_word)
	if prologue.length() < 300:
		findings.append("プロローグが短く、関与理由と状況説明が不足しています。")

	for location_value in scene.scenario_data.get("locations", []):
		var location := location_value as Dictionary
		if str(location.get("first_visit_narration", "")).length() < 80:
			findings.append("%s の初回到着描写が不足しています。" % location.get("id", ""))
		if (location.get("visible_features", []) as Array).is_empty():
			findings.append("%s に到着時に見えるものがありません。" % location.get("id", ""))

	var watchtower = scene.session.locations["frontier_outpost_gate"]
	if watchtower.name != "古い見張り台跡":
		findings.append("前哨基地の表示名が古い見張り台跡へ変更されていません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 箇条書き候補ではなく、現在のNPCへ渡す自然な助言資料が段階ごとに変わるか確認します。
# ----------------------------------------------------------
func test_guidance_changes_with_story_progress() -> void:
	var scene = await spawn_scene()
	var initial_context: Dictionary = build_context(scene, "talk", "次にどうすればいい？")
	if not guidance_ids(initial_context).has("mina_introduces_haru_case"):
		findings.append("開始時にミナからハルの事件へつなぐ導線が選ばれません。")

	scene.session.set_flag("bell_incident_known", true)
	var village_context: Dictionary = build_context(scene, "talk", "どこを調べればいい？")
	if not guidance_ids(village_context).has("mina_guides_to_forest"):
		findings.append("事件認知後にミナから森入口への導線が選ばれません。")

	scene.session.current_location_id = "forest_entrance"
	scene.session.selected_character_id = "toma"
	var forest_context: Dictionary = build_context(scene, "talk", "ここで何を調べる？")
	if not guidance_ids(forest_context).has("toma_guides_forest_search"):
		findings.append("森入口でトーマから現地調査の導線が選ばれません。")

	scene.session.set_flag("investigated_forest_entrance", true)
	var route_context: Dictionary = build_context(scene, "talk", "痕跡の先はどこ？")
	if not guidance_ids(route_context).has("toma_guides_watchtower"):
		findings.append("森の調査後に古い見張り台跡への導線が選ばれません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 重要地点が初期表示されず、正式な手掛かり成立後だけ順番に解放されるか確認します。
# ----------------------------------------------------------
func test_staged_location_unlocks() -> void:
	var scene = await spawn_scene()
	var watchtower = scene.session.locations["frontier_outpost_gate"]
	var cave = scene.session.locations["cave_entrance"]
	if watchtower.known or watchtower.unlocked or cave.known or cave.unlocked:
		findings.append("重要地点が初期状態から解放されています。")

	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("investigated_forest_entrance", true)
	scene.sync_location_access_rules()
	if not watchtower.known or not watchtower.route_known or not watchtower.unlocked:
		findings.append("事件認知と森調査の後に古い見張り台跡が解放されません。")
	if cave.known or cave.unlocked:
		findings.append("ハルの記録より先に岩陰の洞窟が解放されました。")

	scene.session.set_flag("found_haru_record", true)
	scene.sync_location_access_rules()
	if not cave.known or not cave.route_known or not cave.unlocked:
		findings.append("ハルの記録を読んだ後に岩陰の洞窟が解放されません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# ハルの記録から洞窟への道順を得た後、記録を見つけた見張り台から
# そのまま洞窟へ移動できることを確認します。
# 「場所は解放済みだが地図上の接続がない」という進行停止の再発を防ぎます。
# ----------------------------------------------------------
func test_watchtower_to_cave_route() -> void:
	var scene = await spawn_scene()
	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("investigated_forest_entrance", true)
	scene.session.set_flag("found_haru_record", true)
	scene.sync_location_access_rules()
	scene.session.current_location_id = "frontier_outpost_gate"

	# 実ゲームの進行判断と同じ公開コンテキストを使い、正式な移動候補を検査します。
	var context: Dictionary = CONTEXT_SELECTOR.build_public_decision_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		"move",
		"岩陰の洞窟へ移動する"
	)
	var move_ids: Array = []
	for move_value in context.get("available_moves", []):
		move_ids.append(str((move_value as Dictionary).get("id", "")))
	if not move_ids.has("cave_entrance"):
		findings.append("ハルの記録発見後も、古い見張り台跡から岩陰の洞窟へ移動できません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# 初めて着いた時は詳しく、再訪時は既知情報を簡潔に描くことを確認します。
# visited_location_idsがこの切替の正式状態です。
# ----------------------------------------------------------
func test_first_visit_and_revisit_narration() -> void:
	var scene = await spawn_scene()
	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("investigated_forest_entrance", true)
	scene.sync_location_access_rules()
	scene.session.current_location_id = "forest_entrance"
	scene.session.visited_location_ids.append("forest_entrance")
	var watchtower = scene.session.locations["frontier_outpost_gate"]

	scene.move_player_to_location(watchtower)
	var first_text := latest_narration(scene)
	if not first_text.contains("敵の砦ではなく") or not scene.session.visited_location_ids.has("frontier_outpost_gate"):
		findings.append("古い見張り台跡の初回説明または訪問記録が反映されません。")

	scene.move_player_to_location(scene.session.locations["forest_entrance"])
	scene.move_player_to_location(watchtower)
	var revisit_text := latest_narration(scene)
	if first_text == revisit_text or not revisit_text.contains("戻る"):
		findings.append("古い見張り台跡の再訪描写へ切り替わりません。")
	await destroy_scene(scene)


# ----------------------------------------------------------
# テスト補助関数
# シーン生成、コンテキスト作成、ログ抽出を一か所へ集約します。
# ----------------------------------------------------------
func build_context(scene, action_mode: String, user_text: String) -> Dictionary:
	return CONTEXT_SELECTOR.build_context(
		scene.scenario_data,
		scene.session.to_state_snapshot(),
		scene.session.transcript_to_rows(),
		action_mode,
		user_text
	)


func guidance_ids(context: Dictionary) -> Array:
	var result: Array = []
	for guidance_value in context.get("active_guidance", []):
		result.append(str((guidance_value as Dictionary).get("id", "")))
	return result


func latest_narration(scene) -> String:
	for index in range(scene.session.transcript.size() - 1, -1, -1):
		var entry = scene.session.transcript[index]
		if entry.speaker == "narrator":
			return str(entry.text)
	return ""


func spawn_scene():
	var scene := MAIN_SCENE.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func destroy_scene(scene: Node) -> void:
	if scene != null:
		scene.queue_free()
		await process_frame
