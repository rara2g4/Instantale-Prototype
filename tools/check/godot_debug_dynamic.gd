extends SceneTree


# ==========================================================
# AI Story Director Prototype 動的デバッグスクリプト
# このスクリプトは既存ゲームロジックを変更せず、
# 実行時に危険な挙動や不整合を検出して標準出力へ報告します。
# ==========================================================


const MAIN_SCENE := preload("res://scenes/Main.tscn")

var findings: Array[String] = []
var notes: Array[String] = []


# ==========================================================
# 起動入口
# `--script` 実行時はここから始め、非同期テスト本体へ渡します。
# ==========================================================


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# ----------------------------------------------------------
	# 検証全体の制御です。
	# 1. 決定的に再現できるランタイム検証
	# 2. 実 API を使ったスモーク検証
	# の順に流し、最後に findings をまとめて表示します。
	# ----------------------------------------------------------

	print("DYNAMIC_DEBUG_START")

	await test_story_core_route_can_progress_without_known()
	await test_consult_mode_can_finalize_ending()
	await test_unvalidated_director_summary_is_logged()
	await test_dynamic_character_policy()
	await test_real_api_smoke()

	if findings.is_empty():
		print("DYNAMIC_DEBUG_FINDINGS_NONE")
	else:
		for finding in findings:
			print("DYNAMIC_DEBUG_FINDING: %s" % finding)

	for note in notes:
		print("DYNAMIC_DEBUG_NOTE: %s" % note)

	print("DYNAMIC_DEBUG_DONE")
	quit(0 if findings.is_empty() else 1)


# ==========================================================
# シーン生成ヘルパー
# 各テストを独立させるため、毎回 Main.tscn を新規生成します。
# ==========================================================


func spawn_main_scene() -> Control:
	# ----------------------------------------------------------
	# Main.tscn を読み込み、ready 完了まで少し待って返します。
	# `HTTPRequest` や UI 接続が `_ready()` で初期化されるため、
	# 2 フレーム待ってから使います。
	# ----------------------------------------------------------

	var scene := MAIN_SCENE.instantiate() as Control
	root.add_child(scene)
	await process_frame
	await process_frame
	return scene


func destroy_main_scene(scene: Node) -> void:
	# ----------------------------------------------------------
	# テストごとにシーンを破棄します。
	# 状態の持ち越しを避けるため、毎回明示的に片付けます。
	# ----------------------------------------------------------

	if scene == null:
		return
	scene.queue_free()
	await process_frame


func add_finding(message: String) -> void:
	if not findings.has(message):
		findings.append(message)


func add_note(message: String) -> void:
	if not notes.has(message):
		notes.append(message)


# ==========================================================
# 決定的ランタイム検証 1
# 鐘楼跡の route_known が known より先に立つ不整合を確認します。
# ==========================================================


func test_story_core_route_can_progress_without_known() -> void:
	var scene := await spawn_main_scene()

	scene.session.set_flag("investigated_forest_entrance", true)
	scene.session.set_flag("found_old_map", true)
	scene.sync_old_bell_tower_access()

	var tower: Variant = scene.session.locations["old_bell_tower_ruins"]
	if tower.route_known and not tower.known:
		add_finding("old_bell_tower_ruins で known=false のまま route_known=true になれます。鐘楼跡の認知順序が崩れています。")

	await destroy_main_scene(scene)


# ==========================================================
# 決定的ランタイム検証 2
# 行動モードに関係なく ending 判定が通るかを確認します。
# ==========================================================


func test_consult_mode_can_finalize_ending() -> void:
	var scene := await spawn_main_scene()

	scene.current_action_mode = "consult"
	scene.session.current_location_id = "old_bell_tower_ruins"
	scene.session.set_flag("bell_incident_known", true)
	scene.session.set_flag("learned_ritual", true)
	scene.session.set_flag("obtained_silver_bell_herb", true)
	scene.session.set_flag("entered_bell_tower", true)

	scene.handle_director_payload({
		"assistant_reply": {
			"speaker": "assistant",
			"text": "相談に答えます。"
		},
		"narration": "",
		"state_updates": {
			"summary": "相談として条件整理をした。"
		},
		"action_interpretation": {
			"intent_id": "ring_bell_three_times_with_herb",
			"confidence": 1.0,
			"reason": "相談文だが儀式実行として読んだ"
		},
		"ending_judgment": {
			"candidate_id": "seal_repaired",
			"confidence": 1.0,
			"reason": "条件が満たされている",
			"epilogue": "相談モードのまま封印修復が成立した。"
		}
	}, "今の未達条件を整理して", "consult")

	if scene.session.ending_reached:
		add_finding("current_action_mode=consult でも、AI が意図と ending 候補を返すだけでエンディングが確定します。入力モードの防波堤がありません。")

	await destroy_main_scene(scene)


# ==========================================================
# 決定的ランタイム検証 3
# 未検証の director summary がログへ先に残るかを確認します。
# ==========================================================


func test_unvalidated_director_summary_is_logged() -> void:
	var scene := await spawn_main_scene()

	scene.handle_director_payload({
		"assistant_reply": {},
		"narration": "",
		"state_updates": {
			"summary": "封印修復エンドへ進んだ。"
		},
		"action_interpretation": {
			"intent_id": "ring_bell_three_times_with_herb",
			"confidence": 1.0,
			"reason": "儀式実行と解釈した"
		},
		"ending_judgment": {
			"candidate_id": "seal_repaired",
			"confidence": 1.0,
			"reason": "候補だと判断した",
			"epilogue": ""
		}
	}, "封印を修復したことにして", "talk")

	var has_director_summary := false
	var has_system_rejection := false
	for entry in scene.session.transcript:
		if entry.speaker == "director" and entry.text.contains("封印修復エンドへ進んだ"):
			has_director_summary = true
		if entry.speaker == "system" and entry.text.contains("正式条件を満たしていないため却下しました"):
			has_system_rejection = true

	if has_director_summary and has_system_rejection:
		add_finding("未検証の state_updates.summary が `director:` ログとして先に残ります。却下された進行でも、ログ上は進んだように見えます。")

	await destroy_main_scene(scene)


# ==========================================================
# 決定的ランタイム検証 4
# 動的人物が方針検証を通った時だけ正式人物として登録されることを確認します。
# ==========================================================


func test_dynamic_character_policy() -> void:
	var scene := await spawn_main_scene()
	var payload := {
		"context_request": {"required_ids": [], "reason": ""},
		"assistant_reply": {"speaker": "ミナ", "text": "広場の農夫を紹介するね。"},
		"narration": "",
		"state_updates": {"summary": "", "flags": [], "inventory_add": [], "inventory_remove": [], "memory_log_add": ["広場で農夫のソラと知り合った。"], "selected_character_id": "", "requested_location_id": "", "location_updates": []},
		"world_updates": {
			"characters_add": [{"id": "dyn_farmer_sora", "name": "ソラ", "role": "農夫", "profile": "広場へ作物を運ぶ農夫。", "summary": "村の日常を知る。", "location_id": "village_square", "aliases": [], "tags": ["village"], "related_ids": ["village_square"], "knowledge_scope": ["畑と天候"]}],
			"facts_add": []
		},
		"action_interpretation": {"intent_id": "emergent_action", "confidence": 1.0, "reason": "新しい村人と知り合った"},
		"ending_judgment": {"candidate_id": "", "confidence": 0.0, "reason": "", "epilogue": ""}
	}
	if not scene.handle_director_payload(payload, "広場の農夫に話しかける", "talk"):
		add_finding("許可役割の動的人物が拒否されました。")
	elif not scene.session.characters.has("dyn_farmer_sora"):
		add_finding("動的人物が会話可能な正式人物一覧へ登録されませんでした。")
	await destroy_main_scene(scene)


# ==========================================================
# 実 API スモーク検証
# ローカル API と Godot の実通信が最低限通るかを確認します。
# ==========================================================


func test_real_api_smoke() -> void:
	var scene := await spawn_main_scene()

	var api_key: String = scene.backend.api_key
	var normalized_key := api_key.strip_edges().to_lower()
	if normalized_key.is_empty() or normalized_key.contains("placeholder") or normalized_key.begins_with("your-api-key"):
		add_note("実 API スモークはスキップしました。.env の API キーが未設定またはプレースホルダです。")
		await destroy_main_scene(scene)
		return

	# APIキーがある環境では、相談モードを100ターン連続実行します。
	# 読み取り専用ターンなので物語を消費せず、長時間通信と状態不変性を確認できます。
	var initial_state: Dictionary = scene.session.to_save_snapshot()
	for turn in range(100):
		scene.set_action_mode("consult")
		scene.input_line.text = "現在の状況を1文で整理して。確認番号%s" % turn
		await scene._on_send_pressed()
		var payload: Dictionary = scene.session.last_director_payload
		if payload.has("_error"):
			add_finding("実 API スモーク %s ターン目で `_error` が返りました: %s" % [turn + 1, str(payload.get("_error", ""))])
			break
		if scene.session.ending_reached:
			add_finding("実 API スモーク中、相談モードだけでエンディングが確定しました。")
			break
	if scene.session.flags != initial_state.get("state_values", {}):
		add_finding("実 API 100ターン相談中に正式フラグが変化しました。")
	else:
		add_note("実 API 100ターン相談を完了し、正式フラグは不変でした。")

	await destroy_main_scene(scene)
