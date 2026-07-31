extends SceneTree


const LlmConfigScript = preload("res://scripts/infrastructure/llm/LlmConfig.gd")
const ChatCompletionsClientScript = preload(
	"res://scripts/infrastructure/llm/ChatCompletionsClient.gd"
)

var findings: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	test_cli_proxy_config()
	test_openai_config()
	test_invalid_provider()
	finish()


func test_cli_proxy_config() -> void:
	var config = LlmConfigScript.new()
	config.configure_from_env({
		"AI_PROVIDER": "cli_proxy",
		"CLI_PROXY_API_KEY": "test-key",
		"CLI_PROXY_MODEL": "proxy-model",
		"CLI_PROXY_BASE_URL": "http://127.0.0.1:8317/",
		"CLI_PROXY_ENDPOINT": "v1/chat/completions"
	})
	var client = ChatCompletionsClientScript.new(config)
	root.add_child(client)
	var payload: Dictionary = client.build_payload("prompt", "instruction")

	expect_equal(config.connection_label(), "CLIプロキシ", "CLI接続表示")
	expect_equal(client.build_url(), "http://127.0.0.1:8317/v1/chat/completions", "CLI URL")
	expect_equal(str((payload.get("messages", []) as Array)[0].get("role", "")), "system", "CLI命令ロール")
	if not payload.has("max_tokens") or payload.has("max_completion_tokens"):
		findings.append("CLIプロキシ用のトークン上限フィールドが正しくありません。")
	if payload.has("response_format"):
		findings.append("CLIプロキシへOpenAI専用JSON指定を送っています。")
	client.queue_free()


func test_openai_config() -> void:
	var config = LlmConfigScript.new()
	config.configure_from_env({
		"AI_PROVIDER": "openai",
		"OPENAI_API_KEY": "test-key",
		"OPENAI_MODEL": "openai-model",
		"OPENAI_BASE_URL": "https://api.openai.com",
		"OPENAI_ENDPOINT": "/v1/chat/completions"
	})
	var client = ChatCompletionsClientScript.new(config)
	root.add_child(client)
	var payload: Dictionary = client.build_payload("prompt", "instruction")

	expect_equal(config.connection_label(), "OpenAI API", "OpenAI接続表示")
	expect_equal(client.build_url(), "https://api.openai.com/v1/chat/completions", "OpenAI URL")
	expect_equal(str((payload.get("messages", []) as Array)[0].get("role", "")), "developer", "OpenAI命令ロール")
	if not payload.has("max_completion_tokens") or payload.has("max_tokens"):
		findings.append("OpenAI用のトークン上限フィールドが正しくありません。")
	if not payload.has("response_format"):
		findings.append("OpenAI用のJSON応答指定がありません。")
	client.queue_free()


func test_invalid_provider() -> void:
	var config = LlmConfigScript.new()
	config.configure_from_env({"AI_PROVIDER": "unknown"})
	if config.configuration_error.is_empty():
		findings.append("未知のAI_PROVIDERが設定エラーになりません。")


func expect_equal(actual: Variant, expected: Variant, label: String) -> void:
	if actual != expected:
		findings.append("%s: expected=%s actual=%s" % [label, expected, actual])


func finish() -> void:
	if findings.is_empty():
		print("LLM_INFRASTRUCTURE_PASS")
		quit(0)
		return
	for finding in findings:
		push_error(finding)
	print("LLM_INFRASTRUCTURE_FAIL count=%s" % findings.size())
	quit(1)
