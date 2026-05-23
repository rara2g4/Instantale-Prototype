# Instantale Prototype

Godot 4向けの、Instantale(作者: だるまと赤べこ)風AIテキストローグライクRPG最小プロトタイプです。

## 起動

### 別PCでcloneした後の初回セットアップ

Godotは Godot 4.6 でこのプロジェクトフォルダを開いてください。

```powershell
git clone <repository-url>
cd instantale
cd server
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
Copy-Item .env.example .env
```

OpenAI APIモードを使う場合は、`server/.env` の `OPENAI_API_KEY` を自分のAPIキーに書き換えてください。
mockモードだけで確認する場合は `USE_MOCK=true` のままで動きます。

初回セットアップ後にサーバーを起動する場合:

```powershell
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```

2回目以降は、プロジェクト直下の `run_server.bat` で同じサーバーを起動できます。

### AIサーバー

FastAPIサーバーは `USE_MOCK` でmockモードとOpenAI APIモードを切り替えます。
`.env` が無い場合は `USE_MOCK=true` として動くため、今まで通り固定mock JSONを返します。

初回セットアップ:

```powershell
cd server
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
Copy-Item .env.example .env
```

mockモードで使う場合:

```env
USE_MOCK=true
DEBUG_RULES=true
OPENAI_API_KEY=
OPENAI_MODEL=gpt-5.5
```

OpenAI APIモードで使う場合:

```env
USE_MOCK=false
DEBUG_RULES=true
OPENAI_API_KEY=your_api_key_here
OPENAI_MODEL=gpt-5.5
```

サーバー起動:

```powershell
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```

疎通確認:

```powershell
curl http://127.0.0.1:8000/health
```

Godotは `project.godot` の `[ai] server_url` に設定されたURLへPOSTします。初期値は `http://127.0.0.1:8000/generate` です。
FastAPIサーバーのホストやポートを変える場合は、この `server_url` を変更してください。
Godot側のHTTP通信は60秒でタイムアウトします。通信開始時はゲーム画面のログに「AIが考え中...」と表示し、OpenAI応答待ちのタイムアウト、サーバー未起動、URL間違い、HTTPステータス200以外を分けてエラー表示します。
Godotから送信された `player_action` と `game_state` は、uvicornを起動しているPowerShellのサーバーログで確認できます。
`USE_MOCK=true` の場合は固定JSONを返し、`USE_MOCK=false` の場合だけOpenAI APIを呼びます。
サーバー側では `game_state.location` に応じて `location_rules` を選び、AIにはその場所で出してよい要素、起こり得る出来事、危険度、禁止イベントを渡します。
`DEBUG_RULES=true` の場合は、Godot画面の「適用中の場所ルール」欄に、サーバーが適用した `location_rules` の一部を表示します。本番で隠す場合は `DEBUG_RULES=false` にします。

送信JSON:

```json
{
  "player_action": "森に入って薬草を探す",
  "game_state": {
    "hp": 10,
    "gold": 0,
    "location": "はじまりの村",
    "inventory": [],
    "player_status": "normal",
    "area_alert_state": "calm",
    "village_reputation": 0
  }
}
```

mock応答JSON:

```json
{
  "narration": "霧が足元を覆い、湿った草の匂いが濃くなる。近くの枝に小さな獣の毛が残っている。",
  "hp_change": -1,
  "gold_change": 0,
  "items_add": ["湿った薬草"],
  "location": "霧の森",
  "status_updates": {
    "player_status": null,
    "area_alert_state": null,
    "village_reputation": null,
    "village_reputation_change": 0
  },
  "choices": [
    "薬草を探す",
    "獣の足跡を追う",
    "霧の奥を調べる"
  ],
  "debug_location_rule": {
    "location": "はじまりの村",
    "danger_level": "low",
    "allowed_topics": ["村人との会話", "宿屋や広場", "簡単な買い物", "霧の森への噂"],
    "possible_events": ["村人に噂を聞く", "宿屋で休む", "掲示板を調べる", "霧の森へ向かう"]
  }
}
```

### Godot

1. Godot 4.6でこのフォルダを開きます。
2. `scenes/Main.tscn` がメインシーンとして設定されています。
3. AIサーバーを起動した状態で実行します。
4. 入力欄に自然言語の行動を入れると、サーバーのJSONがGameStateに反映されます。

## 構成

- `scripts/Main.gd`: 画面の入力、ログ表示、ボタン操作を担当します。
- `scripts/GameState.gd`: HP、Gold、Location、Inventory、player_status、area_alert_state、village_reputationの状態を管理します。
- `scripts/AIClient.gd`: ローカルFastAPIサーバーへHTTP POSTします。Godot側はOpenAI APIキーを扱いません。
- `server/main.py`: FastAPIのAIサーバーです。`/generate` がmockまたはOpenAI APIのJSONを返します。
- `server/app/schemas.py`: FastAPIのリクエスト/レスポンス型とAI応答型を定義します。
- `server/app/services/openai_service.py`: OpenAI API呼び出し処理を担当します。
- `server/data/location_rules.json`: 場所ごとの `allowed_topics` / `possible_events` / `danger_level` / `forbidden_events` を定義します。
- `server/prompts/game_master.md`: AIゲームマスター用のsystem promptです。
- `server/requirements.txt`: AIサーバー用のPython依存関係です。
- `server/.env.example`: `USE_MOCK`、`OPENAI_API_KEY`、`OPENAI_MODEL` の設定例です。
- `scripts/SaveManager.gd`: `user://savegame.json` へJSON形式でセーブ/ロードします。
- `scenes/Main.tscn`: 1画面だけのUIシーンです。

## セーブデータ

現在のセーブデータ形式は `version: 1` です。versionが無い古いセーブデータはversion 1相当として読み込みます。GodotのJSON読み込みで `1.0` と解釈された場合もversion 1として扱います。未対応versionや不正なversion形式のセーブデータはロードせず、ゲーム画面のログにエラーを表示します。

```json
{
  "version": 1,
  "hp": 20,
  "gold": 0,
  "location": "はじまりの村",
  "inventory": [],
  "player_status": "normal",
  "area_alert_state": "calm",
  "village_reputation": 0
}
```

## AI応答JSONの形

`server/main.py` の `/generate` は、mockモードでもOpenAI APIモードでも次の形のJSONを返します。

```json
{
  "narration": "表示する本文",
  "hp_change": 0,
  "gold_change": 0,
  "items_add": [],
  "location": "はじまりの村",
  "status_updates": {
    "player_status": null,
    "area_alert_state": null,
    "village_reputation": null,
    "village_reputation_change": 0
  },
  "choices": [
    "周囲を見回す",
    "近くの人に話しかける",
    "慎重に先へ進む"
  ],
  "debug_location_rule": {
    "location": "はじまりの村",
    "danger_level": "low",
    "allowed_topics": ["村人との会話", "宿屋や広場"],
    "possible_events": ["村人に噂を聞く", "宿屋で休む"]
  }
}
```

`AIClient.gd` がHTTP POSTし、`Main.gd` がレスポンスJSONをパースします。`choices` は「次の行動候補」欄に縦並びのボタンとして表示されます。`debug_location_rule` は `DEBUG_RULES=true` のときだけ「適用中の場所ルール」欄に表示されます。ボタンを押すと文言が入力欄に入り、プレイヤーは編集してから送信できます。`GameState.gd` は従来通り `hp_change` / `gold_change` / `items_add` / `location` を反映し、追加で `status_updates` の `player_status` / `area_alert_state` / `village_reputation` / `village_reputation_change` を反映します。

`player_status` が `imprisoned` の間は通常の食事、買い物、自由移動はできません。投獄中は「大人しく裁きを待つ」「謝罪する」「罰金を払う」「ローワンに弁明する」「脱獄を試みる」などの行動に寄り、`status_updates` によって `normal` / `restrained` / `fugitive` などへ遷移します。

## 場所ルール

`server/data/location_rules.json` には、まず次の3つの場所の `location_rules` があります。

- `はじまりの村`
- `霧の森`
- `古い洞窟`

各場所は `allowed_topics` / `possible_events` / `danger_level` / `forbidden_events` を持ちます。`はじまりの村` には暴力行為、拘束中、投獄中の制限を扱う `state_reactions` もあります。mockモードでも現在地と入力内容に応じた返答を返し、OpenAI APIモードでは該当する場所ルールを `server/prompts/game_master.md` のsystem promptと一緒に入力へ含めます。
