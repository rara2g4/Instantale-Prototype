class_name SaveManager
extends RefCounted

const SAVE_PATH: String = "user://savegame.json"
const SUPPORTED_VERSION: int = 1


func save_game(state_data: Dictionary) -> Error:
	# user:// はGodotが用意するアプリ用保存先です。OSごとの差を吸収できます。
	var file: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()

	file.store_string(JSON.stringify(state_data, "\t"))
	return OK


func load_game() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {
			"ok": false,
			"error": "セーブファイルがまだありません。",
			"data": {},
		}

	var file: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error": "セーブファイルを開けませんでした。Error: %s" % FileAccess.get_open_error(),
			"data": {},
		}

	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {
			"ok": false,
			"error": "セーブファイルのJSON形式が正しくありません。",
			"data": {},
		}

	var data: Dictionary = parsed as Dictionary
	var version_result: Dictionary = _validate_save_version(data)
	if not bool(version_result.get("ok", false)):
		return version_result

	return {
		"ok": true,
		"error": "",
		"data": data,
	}


func _validate_save_version(data: Dictionary) -> Dictionary:
	# versionが無い古いセーブは、現在のversion 1相当として扱います。
	var version_value: Variant = data.get("version", SUPPORTED_VERSION)
	var version_result: Dictionary = _parse_save_version(version_value)
	if not bool(version_result.get("ok", false)):
		return {
			"ok": false,
			"error": "セーブデータversionの形式が正しくありません。version: %s" % str(version_value),
			"data": {},
		}

	var version: int = int(version_result.get("version", SUPPORTED_VERSION))
	if version == SUPPORTED_VERSION:
		data["version"] = version
		return {
			"ok": true,
			"error": "",
			"data": data,
		}

	return {
		"ok": false,
		"error": "未対応のセーブデータversionです。version: %s / 対応version: %s" % [version, SUPPORTED_VERSION],
		"data": {},
	}


func _parse_save_version(version_value: Variant) -> Dictionary:
	var version_type: int = typeof(version_value)
	if version_type == TYPE_INT:
		return {
			"ok": true,
			"version": int(version_value),
		}

	if version_type == TYPE_FLOAT:
		var version_float: float = float(version_value)
		if version_float == floor(version_float):
			return {
				"ok": true,
				"version": int(version_float),
			}
		return {
			"ok": false,
			"version": 0,
		}

	var version_text: String = str(version_value).strip_edges()
	if version_text.is_valid_int():
		return {
			"ok": true,
			"version": int(version_text),
		}
	if version_text.is_valid_float():
		var text_float: float = float(version_text)
		if text_float == floor(text_float):
			return {
				"ok": true,
				"version": int(text_float),
			}

	return {
		"ok": false,
		"version": 0,
	}
