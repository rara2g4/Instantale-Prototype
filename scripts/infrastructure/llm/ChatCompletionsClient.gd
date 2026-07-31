extends Node


# ==========================================================
# Chat Completions互換APIクライアント
# HTTP通信、再試行、キャンセル、応答本文の抽出だけを担当します。
# ゲーム状態やUIはこのクラスへ入れません。
# ==========================================================


const MAX_API_ERROR_CHARS := 2000
const MAX_STORED_RAW_TEXT_CHARS := 4000
const MAX_OUTPUT_TOKENS := 2200
const REQUEST_ATTEMPTS := 2
const DEFAULT_TIMEOUT_SECONDS := 45.0
const RESPONSE_BODY_SIZE_LIMIT := 1000000

var config: RefCounted
var provider: String
var api_key: String
var api_key_env_name: String
var model: String
var base_url: String
var endpoint: String
var instruction_role: String
var token_limit_field: String
var force_json_response: bool
var configuration_error: String
var http_request: HTTPRequest
var cancel_requested: bool = false
var request_in_flight: bool = false


func _init(p_config: RefCounted) -> void:
	config = p_config
	provider = config.provider
	api_key = config.api_key
	api_key_env_name = config.api_key_env_name
	model = config.model
	base_url = config.base_url
	endpoint = config.endpoint
	instruction_role = config.instruction_role
	token_limit_field = config.token_limit_field
	force_json_response = config.force_json_response
	configuration_error = config.configuration_error

	http_request = HTTPRequest.new()
	http_request.name = "ApiHttpRequest"
	http_request.timeout = DEFAULT_TIMEOUT_SECONDS
	http_request.body_size_limit = RESPONSE_BODY_SIZE_LIMIT
	add_child(http_request)


func set_timeout(seconds: float) -> void:
	http_request.timeout = seconds


func begin_turn_request() -> void:
	# 1ターン内の追加情報要求・修正再問い合わせは、同じキャンセル状態を共有します。
	cancel_requested = false


func cancel_current_request() -> void:
	# HTTPRequest.cancel_request()だけではrequest_completedが発火しない場合があるため、
	# 実通信を止めた後に中止結果のシグナルも明示的に発火します。
	cancel_requested = true
	if http_request == null or not request_in_flight:
		return
	http_request.cancel_request()
	request_in_flight = false
	http_request.request_completed.emit(
		HTTPRequest.RESULT_REQUEST_FAILED,
		0,
		PackedStringArray(),
		PackedByteArray()
	)


func request_json_object(
	prompt: String,
	instruction: String,
	maximum_attempts: int = REQUEST_ATTEMPTS
) -> Dictionary:
	var generation_result: Dictionary = await generate_text(prompt, instruction, maximum_attempts)
	if not bool(generation_result.get("ok", false)):
		return {
			"_error": _bounded_api_text(
				str(generation_result.get("error", "API通信に失敗しました。"))
			)
		}

	var raw_text := str(generation_result.get("text", ""))
	var parsed := parse_json_object_from_text(raw_text)
	if parsed.is_empty():
		return {
			"_error": "AI の返答を JSON として解釈できませんでした。",
			"_raw_text": _bounded_api_text(raw_text)
		}
	parsed["_raw_text"] = _bounded_api_text(raw_text, MAX_STORED_RAW_TEXT_CHARS)
	return parsed


func generate_text(
	prompt: String,
	instruction: String,
	maximum_attempts: int = REQUEST_ATTEMPTS
) -> Dictionary:
	if cancel_requested:
		return {"ok": false, "text": "", "error": "プレイヤーがAI問い合わせを中止しました。"}
	if not configuration_error.is_empty():
		return {"ok": false, "text": "", "error": configuration_error}
	if api_key.is_empty():
		return {
			"ok": false,
			"text": "",
			"error": "API キーが見つかりません。.env に %s を設定してください。" % api_key_env_name
		}

	var payload := build_payload(prompt, instruction)
	var headers := [
		"Authorization: Bearer %s" % api_key,
		"Content-Type: application/json"
	]
	var last_error := "API通信に失敗しました。"
	var attempts := clampi(maximum_attempts, 1, REQUEST_ATTEMPTS)

	for attempt in range(attempts):
		if cancel_requested:
			return {"ok": false, "text": "", "error": "プレイヤーがAI問い合わせを中止しました。"}

		var request_error := http_request.request(
			build_url(),
			headers,
			HTTPClient.METHOD_POST,
			JSON.stringify(payload)
		)
		if request_error != OK:
			request_in_flight = false
			last_error = "API リクエスト開始に失敗しました: %s" % request_error
			if attempt + 1 < attempts:
				await _wait_before_retry(attempt)
				continue
			return {"ok": false, "text": "", "error": last_error}

		request_in_flight = true
		var result: Array = await http_request.request_completed
		request_in_flight = false
		if cancel_requested:
			return {"ok": false, "text": "", "error": "プレイヤーがAI問い合わせを中止しました。"}

		var request_result := int(result[0])
		var response_code := int(result[1])
		var body: PackedByteArray = result[3]
		var body_text := body.get_string_from_utf8()
		if request_result != HTTPRequest.RESULT_SUCCESS:
			last_error = "API通信が完了しませんでした: result=%s" % request_result
			if attempt + 1 < attempts:
				await _wait_before_retry(attempt)
				continue
			return {"ok": false, "text": "", "error": last_error}
		if response_code != 200:
			last_error = (
				"API エラー status=%s body=%s"
				% [response_code, _bounded_api_text(body_text)]
			)
			if attempt + 1 < attempts and (response_code == 429 or response_code >= 500):
				await _wait_before_retry(attempt)
				continue
			return {"ok": false, "text": "", "error": last_error}

		var parsed := JSON.new()
		if parsed.parse(body_text) != OK:
			return {
				"ok": false,
				"text": "",
				"error": "API 応答 JSON の解析に失敗しました: %s" % _bounded_api_text(body_text)
			}

		var extracted := extract_text(parsed.data)
		if extracted.is_empty():
			return {
				"ok": false,
				"text": "",
				"error": "LLM 応答の本文を取得できませんでした: %s" % _bounded_api_text(body_text)
			}
		return {"ok": true, "text": extracted.strip_edges(), "error": ""}
	return {"ok": false, "text": "", "error": last_error}


func build_payload(prompt: String, instruction: String) -> Dictionary:
	var payload := {
		"model": model,
		"messages": [
			{
				"role": instruction_role,
				"content": instruction
			},
			{
				"role": "user",
				"content": prompt
			}
		],
		"stream": false
	}
	payload[token_limit_field] = MAX_OUTPUT_TOKENS
	if force_json_response:
		payload["response_format"] = {"type": "json_object"}
	return payload


func build_url() -> String:
	var cleaned_base := base_url
	while cleaned_base.ends_with("/"):
		cleaned_base = cleaned_base.substr(0, cleaned_base.length() - 1)
	var cleaned_endpoint := endpoint
	if not cleaned_endpoint.begins_with("/"):
		cleaned_endpoint = "/" + cleaned_endpoint
	return cleaned_base + cleaned_endpoint


func parse_json_object_from_text(raw_text: String) -> Dictionary:
	var cleaned := raw_text.strip_edges()
	if cleaned.begins_with("```"):
		cleaned = cleaned.replace("```json", "").replace("```JSON", "").replace("```", "").strip_edges()

	var parsed := JSON.new()
	if parsed.parse(cleaned) == OK and typeof(parsed.data) == TYPE_DICTIONARY:
		return parsed.data

	var start_index := cleaned.find("{")
	var end_index := cleaned.rfind("}")
	if start_index < 0 or end_index < start_index:
		return {}

	var json_slice := cleaned.substr(start_index, end_index - start_index + 1)
	var fallback := JSON.new()
	if fallback.parse(json_slice) == OK and typeof(fallback.data) == TYPE_DICTIONARY:
		return fallback.data
	return {}


func extract_text(response_json: Variant) -> String:
	if typeof(response_json) != TYPE_DICTIONARY:
		return ""
	if response_json.has("choices"):
		var choices_value: Variant = response_json["choices"]
		if choices_value is Array:
			var choices: Array = choices_value
			if choices.is_empty():
				return ""
			var first_choice: Variant = choices[0]
			if typeof(first_choice) == TYPE_DICTIONARY and first_choice.has("message"):
				var message: Variant = first_choice["message"]
				if typeof(message) == TYPE_DICTIONARY and message.has("content"):
					var content: Variant = message["content"]
					if content is String:
						return content
					if content is Array:
						var pieces: Array = []
						for part in content:
							if typeof(part) == TYPE_DICTIONARY and part.get("type", "") == "text":
								pieces.append(str(part.get("text", "")))
						return "".join(pieces)
	if response_json.has("output_text"):
		return str(response_json["output_text"])
	return ""


func _wait_before_retry(attempt: int) -> void:
	# 429や一時障害へ即時再送すると同じ失敗を繰り返すため、短い待機を入れます。
	if http_request != null and http_request.get_tree() != null:
		await http_request.get_tree().create_timer(0.75 * float(attempt + 1)).timeout


func _bounded_api_text(text: String, maximum: int = MAX_API_ERROR_CHARS) -> String:
	return text if text.length() <= maximum else "%s ...(truncated)" % text.substr(0, maximum)
