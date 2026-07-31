extends RefCounted


# ==========================================================
# LLM接続設定
# .envの読み込みと、接続先ごとの差分だけを担当します。
# HTTP通信やゲーム進行はこのクラスへ入れません。
# ==========================================================


const PROVIDER_CLI_PROXY := "cli_proxy"
const PROVIDER_OPENAI := "openai"
const DEFAULT_CLI_PROXY_MODEL := "gpt-5.4-mini"
const DEFAULT_OPENAI_MODEL := "gpt-5.6-sol"
const DEFAULT_CHAT_COMPLETIONS_ENDPOINT := "/v1/chat/completions"

var provider: String = PROVIDER_CLI_PROXY
var api_key: String = ""
var api_key_env_name: String = ""
var model: String = ""
var base_url: String = ""
var endpoint: String = DEFAULT_CHAT_COMPLETIONS_ENDPOINT
var instruction_role: String = "system"
var token_limit_field: String = "max_tokens"
var force_json_response: bool = false
var configuration_error: String = ""


func load_from_project() -> void:
	configure_from_env(_load_available_env())


func configure_from_env(env: Dictionary) -> void:
	# Dictionaryを受け取る入口を分け、実際の.envを使わず設定をテストできるようにします。
	provider = _get_env_value(env, "AI_PROVIDER", PROVIDER_CLI_PROXY).strip_edges().to_lower()
	api_key = ""
	api_key_env_name = ""
	model = ""
	base_url = ""
	endpoint = DEFAULT_CHAT_COMPLETIONS_ENDPOINT
	instruction_role = "system"
	token_limit_field = "max_tokens"
	force_json_response = false
	configuration_error = ""

	if provider == PROVIDER_OPENAI:
		api_key = _get_env_value(env, "OPENAI_API_KEY", "")
		api_key_env_name = "OPENAI_API_KEY"
		model = _get_env_value(env, "OPENAI_MODEL", DEFAULT_OPENAI_MODEL)
		base_url = _get_env_value(env, "OPENAI_BASE_URL", "https://api.openai.com")
		endpoint = _get_env_value(env, "OPENAI_ENDPOINT", DEFAULT_CHAT_COMPLETIONS_ENDPOINT)
		instruction_role = "developer"
		token_limit_field = "max_completion_tokens"
		force_json_response = true
		return

	if provider == PROVIDER_CLI_PROXY:
		api_key = _get_env_value(env, "CLI_PROXY_API_KEY", "")
		api_key_env_name = "CLI_PROXY_API_KEY"
		model = _get_env_value(env, "CLI_PROXY_MODEL", DEFAULT_CLI_PROXY_MODEL)
		base_url = _get_env_value(env, "CLI_PROXY_BASE_URL", "http://127.0.0.1:8317")
		endpoint = _get_env_value(env, "CLI_PROXY_ENDPOINT", DEFAULT_CHAT_COMPLETIONS_ENDPOINT)
		return

	configuration_error = (
		"AI_PROVIDER は cli_proxy または openai を指定してください。現在値: %s"
		% provider
	)


func connection_label() -> String:
	if provider == PROVIDER_OPENAI:
		return "OpenAI API"
	if provider == PROVIDER_CLI_PROXY:
		return "CLIプロキシ"
	return provider


static func _strip_optional_quotes(value: String) -> String:
	var cleaned := value.strip_edges()
	if cleaned.length() >= 2:
		var first := cleaned.substr(0, 1)
		var last := cleaned.substr(cleaned.length() - 1, 1)
		if first == last and (first == "\"" or first == "'"):
			return cleaned.substr(1, cleaned.length() - 2)
	return cleaned


static func _load_env_file(path: String) -> Dictionary:
	var env := {}
	if not FileAccess.file_exists(path):
		return env

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return env

	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#") or not line.contains("="):
			continue

		var separator_index := line.find("=")
		var key := line.substr(0, separator_index).strip_edges()
		var value := _strip_optional_quotes(line.substr(separator_index + 1))
		if not key.is_empty():
			env[key] = value
	return env


static func _load_available_env() -> Dictionary:
	# 後から読む.env.localを優先します。
	var env := {}
	for path in ["res://.env", "res://.env.local"]:
		var loaded := _load_env_file(path)
		for key in loaded.keys():
			env[key] = loaded[key]
	return env


static func _get_env_value(env: Dictionary, key: String, fallback: String = "") -> String:
	# 既存挙動を維持し、.env、OS環境変数、fallbackの順に探します。
	if env.has(key):
		return str(env[key])
	if OS.has_environment(key):
		return OS.get_environment(key)
	return fallback
