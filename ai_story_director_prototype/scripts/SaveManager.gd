extends RefCounted
class_name SaveManager


# ==========================================================
# セーブ・ロード管理
# シナリオ原本と可変状態を分離し、追記型チェックポイントで永続化します。
# ==========================================================


const DEFAULT_SAVE_ROOT := "user://saves"
const SAVE_FORMAT_VERSION := 2
const MAX_CHECKPOINTS := 1000000
const CHECKPOINT_COMPACTION_INTERVAL := 50


static func save_bundle(slot_id: String, bundle: Dictionary) -> Dictionary:
	# ----------------------------------------------------------
	# 保存手順の根幹です。
	# 1. 内容ハッシュ付きscenarioファイルを書く
	# 2. 今回増えたログだけを含むcheckpointを書く
	# 3. 最後にmanifestを置換する
	# 途中終了してもmanifestが指す旧checkpointは壊れません。
	# ----------------------------------------------------------

	var safe_slot_id := _sanitize_slot_id(slot_id)
	if safe_slot_id.is_empty():
		return _result(false, "セーブスロットIDが不正です。")
	var slot_dir := "%s/%s" % [get_save_root(), safe_slot_id]
	var checkpoints_dir := "%s/checkpoints" % slot_dir
	var mkdir_result := _ensure_directory(checkpoints_dir)
	if not bool(mkdir_result.get("ok", false)):
		return mkdir_result

	var scenario := bundle.get("scenario", {}) as Dictionary
	var state_snapshot := bundle.get("state_snapshot", {}) as Dictionary
	var transcript: Array = bundle.get("transcript", [])
	var turn_events: Array = bundle.get("turn_events", [])
	var scenario_json := JSON.stringify(scenario)
	var scenario_hash := scenario_json.sha256_text().substr(0, 24)
	var scenario_file := "scenario_%s.json" % scenario_hash
	var scenario_path := "%s/%s" % [slot_dir, scenario_file]
	if not FileAccess.file_exists(scenario_path):
		var scenario_write := _write_text_atomic(scenario_path, JSON.stringify(scenario, "\t"))
		if not bool(scenario_write.get("ok", false)):
			return scenario_write

	var previous_manifest_value: Variant = _read_json("%s/manifest.json" % slot_dir)
	var previous_manifest := previous_manifest_value as Dictionary if previous_manifest_value is Dictionary else {}
	var previous_version := int(previous_manifest.get("save_format_version", 0))
	var sequence := int(previous_manifest.get("checkpoint_sequence", 0)) + 1 if previous_version == SAVE_FORMAT_VERSION else 1
	if sequence < 1 or sequence > MAX_CHECKPOINTS:
		return _result(false, "チェックポイント数が上限を超えました。新しいスロットへ保存してください。")

	var previous_transcript_count := int(previous_manifest.get("transcript_count", 0))
	var previous_event_count := int(previous_manifest.get("turn_event_count", 0))
	var same_history := previous_version == SAVE_FORMAT_VERSION \
		and str(previous_manifest.get("scenario_file", "")) == scenario_file \
		and previous_transcript_count >= 0 and previous_transcript_count <= transcript.size() \
		and previous_event_count >= 0 and previous_event_count <= turn_events.size() \
		and str(previous_manifest.get("transcript_tail_hash", "")) == _history_tail_hash(transcript, previous_transcript_count) \
		and str(previous_manifest.get("turn_event_tail_hash", "")) == _history_tail_hash(turn_events, previous_event_count)
	var compact_history := same_history and sequence % CHECKPOINT_COMPACTION_INTERVAL == 0
	var reset_history := not same_history or compact_history
	var transcript_start := previous_transcript_count if not reset_history else 0
	var event_start := previous_event_count if not reset_history else 0
	var checkpoint := {
		"save_format_version": SAVE_FORMAT_VERSION,
		"sequence": sequence,
		"scenario_file": scenario_file,
		"reset_history": reset_history,
		"state_snapshot": state_snapshot,
		"dynamic_world": bundle.get("dynamic_world", {}),
		"narrative_memory": bundle.get("narrative_memory", {}),
		# UI通知は物語本文と分離して保存します。ロード後も直前の失敗理由を
		# デバッグ確認できますが、AIへ送るtranscriptには混入しません。
		"ui_notifications": bundle.get("ui_notifications", []),
		"transcript_delta": transcript.slice(transcript_start),
		"turn_events_delta": turn_events.slice(event_start),
		"transcript_count": transcript.size(),
		"turn_event_count": turn_events.size()
	}
	var checkpoint_name := "%08d.json" % sequence
	var checkpoint_write := _write_json_atomic("%s/%s" % [checkpoints_dir, checkpoint_name], checkpoint)
	if not bool(checkpoint_write.get("ok", false)):
		return checkpoint_write

	var scenario_id := str((scenario.get("scenario", {}) as Dictionary).get("id", ""))
	var history_start_sequence := sequence if reset_history else int(previous_manifest.get("history_start_sequence", 1))
	var manifest := {
		"save_format_version": SAVE_FORMAT_VERSION,
		"scenario_id": scenario_id,
		"scenario_file": scenario_file,
		"scenario_hash": scenario_hash,
		"saved_at": Time.get_datetime_string_from_system(true),
		"turn_count": int(state_snapshot.get("turn_count", 0)),
		"checkpoint_sequence": sequence,
		"history_start_sequence": history_start_sequence,
		"transcript_count": transcript.size(),
		"turn_event_count": turn_events.size(),
		"transcript_tail_hash": _history_tail_hash(transcript, transcript.size()),
		"turn_event_tail_hash": _history_tail_hash(turn_events, turn_events.size())
	}
	var manifest_write := _write_json_atomic("%s/manifest.json" % slot_dir, manifest)
	if not bool(manifest_write.get("ok", false)):
		return manifest_write
	return _result(true, "セーブしました: %s" % safe_slot_id)


static func load_bundle(slot_id: String) -> Dictionary:
	# ----------------------------------------------------------
	# manifestが指す確定済みチェックポイントだけを読みます。
	# manifestより新しい孤立ファイルは、途中終了時の残骸なので無視します。
	# ----------------------------------------------------------

	var safe_slot_id := _sanitize_slot_id(slot_id)
	if safe_slot_id.is_empty():
		return {"ok": false, "message": "セーブスロットIDが不正です。"}
	var slot_dir := "%s/%s" % [get_save_root(), safe_slot_id]
	var manifest_value: Variant = _read_json("%s/manifest.json" % slot_dir)
	if not (manifest_value is Dictionary):
		return {"ok": false, "message": "セーブデータがないか、manifestが破損しています: %s" % safe_slot_id}
	var manifest := manifest_value as Dictionary
	var version := int(manifest.get("save_format_version", 0))
	if version == 1:
		return _load_legacy_bundle(slot_dir, safe_slot_id, manifest)
	if version != SAVE_FORMAT_VERSION:
		return {"ok": false, "message": "未対応のセーブ形式です: version=%s" % version}

	var sequence := int(manifest.get("checkpoint_sequence", 0))
	var history_start_sequence := int(manifest.get("history_start_sequence", 1))
	var scenario_file := str(manifest.get("scenario_file", ""))
	if sequence < 1 or sequence > MAX_CHECKPOINTS:
		return {"ok": false, "message": "manifestのcheckpoint_sequenceが不正です。"}
	if history_start_sequence < 1 or history_start_sequence > sequence:
		return {"ok": false, "message": "manifestのhistory_start_sequenceが不正です。"}
	if not _is_safe_scenario_file(scenario_file):
		return {"ok": false, "message": "manifestのscenario_fileが不正です。"}
	var scenario_value: Variant = _read_json("%s/%s" % [slot_dir, scenario_file])
	if not (scenario_value is Dictionary):
		return {"ok": false, "message": "保存シナリオを読み込めません。"}
	var scenario := scenario_value as Dictionary
	var scenario_json := JSON.stringify(scenario)
	if scenario_json.sha256_text().substr(0, 24) != str(manifest.get("scenario_hash", "")):
		return {"ok": false, "message": "保存シナリオのハッシュが一致しません。"}

	var transcript: Array = []
	var turn_events: Array = []
	var latest_checkpoint: Dictionary = {}
	for checkpoint_index in range(history_start_sequence, sequence + 1):
		var checkpoint_path := "%s/checkpoints/%08d.json" % [slot_dir, checkpoint_index]
		var checkpoint_value: Variant = _read_json(checkpoint_path)
		if not (checkpoint_value is Dictionary):
			return {"ok": false, "message": "checkpoint %s が欠落または破損しています。" % checkpoint_index}
		var checkpoint := checkpoint_value as Dictionary
		if int(checkpoint.get("save_format_version", 0)) != SAVE_FORMAT_VERSION or int(checkpoint.get("sequence", 0)) != checkpoint_index:
			return {"ok": false, "message": "checkpoint %s の形式が不正です。" % checkpoint_index}
		if bool(checkpoint.get("reset_history", false)):
			transcript.clear()
			turn_events.clear()
		var transcript_result := _validate_log_rows(checkpoint.get("transcript_delta", []), "transcript")
		if not bool(transcript_result.get("ok", false)):
			return {"ok": false, "message": str(transcript_result.get("message", "transcriptが破損しています。"))}
		transcript.append_array(transcript_result.get("rows", []))
		var event_result := _validate_dictionary_rows(checkpoint.get("turn_events_delta", []), "turn_events")
		if not bool(event_result.get("ok", false)):
			return {"ok": false, "message": str(event_result.get("message", "turn_eventsが破損しています。"))}
		turn_events.append_array(event_result.get("rows", []))
		latest_checkpoint = checkpoint

	if transcript.size() != int(manifest.get("transcript_count", -1)) or turn_events.size() != int(manifest.get("turn_event_count", -1)):
		return {"ok": false, "message": "manifestと履歴件数が一致しません。"}
	var state_snapshot := latest_checkpoint.get("state_snapshot", {}) as Dictionary
	if int(state_snapshot.get("turn_count", -1)) != int(manifest.get("turn_count", -2)):
		return {"ok": false, "message": "manifestと状態のturn_countが一致しません。"}
	var scenario_id := str((scenario.get("scenario", {}) as Dictionary).get("id", ""))
	if scenario_id != str(manifest.get("scenario_id", "")) or str(state_snapshot.get("scenario_id", "")) != scenario_id:
		return {"ok": false, "message": "セーブ内のscenario_idが一致しません。"}

	return {
		"ok": true,
		"message": "ロードしました: %s" % safe_slot_id,
		"manifest": manifest,
		"scenario": scenario,
		"state_snapshot": state_snapshot,
		"dynamic_world": latest_checkpoint.get("dynamic_world", {}),
		"narrative_memory": latest_checkpoint.get("narrative_memory", {}),
		"ui_notifications": latest_checkpoint.get("ui_notifications", []),
		"transcript": transcript,
		"turn_events": turn_events
	}


static func _load_legacy_bundle(slot_dir: String, safe_slot_id: String, manifest: Dictionary) -> Dictionary:
	# ----------------------------------------------------------
	# v1セーブを読み込む互換経路です。次回保存時にv2へ移行します。
	# 壊れたJSONL行は黙って捨てず、ロード失敗として通知します。
	# ----------------------------------------------------------

	var transcript_result := _read_json_lines_strict("%s/transcript.jsonl" % slot_dir, "transcript")
	if not bool(transcript_result.get("ok", false)):
		return transcript_result
	var event_result := _read_json_lines_strict("%s/turn_events.jsonl" % slot_dir, "turn_events")
	if not bool(event_result.get("ok", false)):
		return event_result
	var result := {
		"ok": true,
		"message": "旧形式セーブをロードしました: %s" % safe_slot_id,
		"manifest": manifest,
		"scenario": _read_json("%s/scenario.json" % slot_dir),
		"state_snapshot": _read_json("%s/state_snapshot.json" % slot_dir),
		"dynamic_world": _read_json("%s/dynamic_world.json" % slot_dir),
		"narrative_memory": _read_json("%s/narrative_memory.json" % slot_dir),
		"ui_notifications": [],
		"transcript": transcript_result.get("rows", []),
		"turn_events": event_result.get("rows", [])
	}
	for required_key in ["scenario", "state_snapshot", "dynamic_world", "narrative_memory"]:
		if typeof(result[required_key]) != TYPE_DICTIONARY:
			return {"ok": false, "message": "旧セーブデータ `%s` を読み込めません。" % required_key}
	return result


static func _write_json_atomic(path: String, value: Variant) -> Dictionary:
	return _write_text_atomic(path, JSON.stringify(value, "\t"))


static func _write_text_atomic(path: String, text: String) -> Dictionary:
	var temp_path := path + ".tmp"
	var backup_path := path + ".bak"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return _result(false, "一時セーブファイルを開けません: %s" % temp_path)
	file.store_string(text)
	file.flush()
	file.close()

	var absolute_path := ProjectSettings.globalize_path(path)
	var absolute_temp := ProjectSettings.globalize_path(temp_path)
	var absolute_backup := ProjectSettings.globalize_path(backup_path)
	if FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(absolute_backup)
	if FileAccess.file_exists(path):
		var backup_error := DirAccess.rename_absolute(absolute_path, absolute_backup)
		if backup_error != OK:
			return _result(false, "既存セーブの退避に失敗しました: %s" % backup_error)
	var replace_error := DirAccess.rename_absolute(absolute_temp, absolute_path)
	if replace_error != OK:
		if FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(absolute_backup, absolute_path)
		return _result(false, "セーブファイルの置換に失敗しました: %s" % replace_error)
	if FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(absolute_backup)
	return _result(true, "")


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return null
	return parser.data


static func _read_json_lines_strict(path: String, label: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": true, "rows": []}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "message": "%sを開けません。" % label}
	var rows: Array = []
	var line_number := 0
	while not file.eof_reached():
		line_number += 1
		var line := file.get_line().strip_edges()
		if line.is_empty():
			continue
		var parser := JSON.new()
		if parser.parse(line) != OK or typeof(parser.data) != TYPE_DICTIONARY:
			return {"ok": false, "message": "%sの%s行目が破損しています。" % [label, line_number]}
		rows.append(parser.data)
	return {"ok": true, "rows": rows}


static func _validate_log_rows(value: Variant, label: String) -> Dictionary:
	var result := _validate_dictionary_rows(value, label)
	if not bool(result.get("ok", false)):
		return result
	for row_value in result.get("rows", []):
		var row := row_value as Dictionary
		if not (row.get("speaker", null) is String) or not (row.get("text", null) is String):
			return {"ok": false, "message": "%sのspeaker/text型が不正です。" % label}
	return result


static func _validate_dictionary_rows(value: Variant, label: String) -> Dictionary:
	if not (value is Array):
		return {"ok": false, "message": "%sはArrayである必要があります。" % label}
	var rows: Array = []
	for row_value in value:
		if typeof(row_value) != TYPE_DICTIONARY:
			return {"ok": false, "message": "%sにDictionary以外の要素があります。" % label}
		rows.append((row_value as Dictionary).duplicate(true))
	return {"ok": true, "rows": rows}


static func _ensure_directory(path: String) -> Dictionary:
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path))
	if error != OK and error != ERR_ALREADY_EXISTS:
		return _result(false, "セーブフォルダを作成できません: %s" % error)
	return _result(true, "")


static func _is_safe_scenario_file(file_name: String) -> bool:
	return file_name.begins_with("scenario_") and file_name.ends_with(".json") and not file_name.contains("/") and not file_name.contains("\\")


static func _history_tail_hash(rows: Array, count: int) -> String:
	if count <= 0:
		return "empty"
	if count > rows.size():
		return "invalid"
	return JSON.stringify(rows[count - 1]).sha256_text().substr(0, 24)


static func _sanitize_slot_id(slot_id: String) -> String:
	var result := ""
	for index in range(slot_id.length()):
		var character := slot_id.substr(index, 1).to_lower()
		var code := character.unicode_at(0)
		if (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or character in ["_", "-"]:
			result += character
	return result


static func get_save_root() -> String:
	var override_root := OS.get_environment("AI_STORY_SAVE_ROOT").strip_edges()
	return override_root if not override_root.is_empty() else DEFAULT_SAVE_ROOT


static func _result(ok: bool, message: String) -> Dictionary:
	return {"ok": ok, "message": message}
