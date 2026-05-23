class_name AIClient
extends RefCounted

const SERVER_URL_SETTING: String = "ai/server_url"
const REQUEST_TIMEOUT_SECONDS: float = 60.0
const HTTP_STATUS_OK: int = 200


func request_action(http_request: HTTPRequest, player_input: String, state_snapshot: Dictionary) -> Error:
	# 今はローカルFastAPIサーバーへmock通信するだけです。
	# 将来OpenAI APIを使う場合も、Godot側はこの送受信形式を保てます。
	var server_url: String = _server_url()
	if server_url.is_empty():
		push_error("Project Settings に ai/server_url が設定されていません。")
		return FAILED

	http_request.timeout = REQUEST_TIMEOUT_SECONDS

	var payload: Dictionary = {
		"player_action": player_input,
		"game_state": state_snapshot,
	}
	var body: String = JSON.stringify(payload)
	var headers: PackedStringArray = PackedStringArray()
	headers.append("Content-Type: application/json")

	return http_request.request(server_url, headers, HTTPClient.METHOD_POST, body)


func _server_url() -> String:
	var configured_url: String = str(ProjectSettings.get_setting(SERVER_URL_SETTING, ""))
	return configured_url.strip_edges()


static func start_error_message(error: Error) -> String:
	return "AIサーバーに接続できません（リクエスト開始エラー: %s）" % error_string(error)


static func response_error_message(result: int, response_code: int) -> String:
	if result == HTTPRequest.RESULT_TIMEOUT:
		return "AIの返答が時間内に返ってきませんでした"

	if result != HTTPRequest.RESULT_SUCCESS:
		return "AIサーバーに接続できません（%s）" % _request_result_text(result)

	if response_code != HTTP_STATUS_OK:
		return "AIサーバーでエラーが発生しました（HTTPステータス: %s）" % response_code

	return ""


static func _request_result_text(result: int) -> String:
	match result:
		HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH:
			return "レスポンス本文のサイズが正しくありません"
		HTTPRequest.RESULT_CANT_CONNECT:
			return "接続に失敗しました"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "ホスト名を解決できません"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "通信中に接続エラーが発生しました"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLSハンドシェイクに失敗しました"
		HTTPRequest.RESULT_NO_RESPONSE:
			return "サーバーから応答がありません"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "レスポンス本文が大きすぎます"
		HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED:
			return "レスポンス本文の展開に失敗しました"
		HTTPRequest.RESULT_REQUEST_FAILED:
			return "HTTPリクエストに失敗しました"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN:
			return "ダウンロード先ファイルを開けません"
		HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "ダウンロード先ファイルへ書き込めません"
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
			return "リダイレクト回数の上限に達しました"
		HTTPRequest.RESULT_TIMEOUT:
			return "タイムアウトしました"
		_:
			return "通信エラー: %s" % result
