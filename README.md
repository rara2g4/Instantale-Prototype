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
    "player_stats": {
      "max_hp": 20,
      "attack": 3,
      "defense": 1,
      "speed": 1
    },
    "current_enemy": null,
    "encounter_state": null,
    "game_clear": false,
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
  "current_enemy": null,
  "encounter_state": null,
  "game_clear": false,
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
- `scripts/GameState.gd`: HP、Gold、Location、Inventory、player_stats、current_enemy、encounter_state、player_status、area_alert_state、village_reputation、game_clearの状態を管理します。
- `scripts/AIClient.gd`: ローカルFastAPIサーバーへHTTP POSTします。Godot側はOpenAI APIキーを扱いません。
- `server/main.py`: FastAPIのAIサーバーです。`/generate` がmockまたはOpenAI APIのJSONを返します。
- `server/app/schemas.py`: FastAPIのリクエスト/レスポンス型とAI応答型を定義します。
- `server/app/services/openai_service.py`: OpenAI API呼び出し処理を担当します。
- `server/data/location_rules.json`: 場所ごとの `allowed_topics` / `possible_events` / `danger_level` / `forbidden_events` を定義します。
- `server/data/status_rules.json`: `player_status` ごとの許可行動、制限行動、選択肢候補、状態遷移ルールを定義します。
- `server/data/enemy_rules.json`: 戦闘で使う敵のHP、攻撃、防御、速度、ドロップを定義します。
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
  "player_stats": {
    "max_hp": 20,
    "attack": 3,
    "defense": 1,
    "speed": 1
  },
  "current_enemy": null,
  "encounter_state": null,
  "player_status": "normal",
  "area_alert_state": "calm",
  "village_reputation": 0,
  "game_clear": false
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
  "current_enemy": null,
  "encounter_state": null,
  "game_clear": false,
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

`AIClient.gd` がHTTP POSTし、`Main.gd` がレスポンスJSONをパースします。`choices` は「次の行動候補」欄に縦並びのボタンとして表示されます。`debug_location_rule` は `DEBUG_RULES=true` のときだけ「適用中の場所ルール」欄に表示されます。ボタンを押すと文言が入力欄に入り、プレイヤーは編集してから送信できます。`GameState.gd` は従来通り `hp_change` / `gold_change` / `items_add` / `location` を反映し、追加で `current_enemy` / `encounter_state` / `game_clear` / `status_updates` の `player_status` / `area_alert_state` / `village_reputation` / `village_reputation_change` を反映します。

`player_status` ごとの行動制限と遷移ルールは `server/data/status_rules.json` にあります。OpenAI APIモードでは現在の `player_status` に対応する `status_rule` だけをAI入力へ渡し、mockモードでも同じ選択肢候補を使います。内部値は `normal` / `restrained` / `imprisoned` / `fugitive` / `hostile` / `combat` / `dead` です。

## 簡易戦闘

プレイヤーの戦闘値は `GameState.player_stats` に保存されます。初期値は `max_hp: 20`、`attack: 3`、`defense: 1`、`speed: 1` です。既存の `hp` は現在HPで、最大HPは `player_stats.max_hp` として扱います。

敵データは `server/data/enemy_rules.json` にあり、現在は `小さな魔物`、`洞窟ゴブリン`、`魔王` を定義しています。戦闘中は `GameState.current_enemy` に敵の現在HPなどが入り、敵がいる間は `player_status` は `combat` として扱われます。

戦闘開始前には `GameState.encounter_state` に敵の気配を保存できます。霧の森や洞窟で探索すると、まず `enemy_presence` の `detected` 状態になり、choicesは `気配の正体を調べる` / `武器を構える` / `その場を離れる` / `そっと様子を見る` に寄ります。この状態で攻撃や接近を選んだ場合だけ `current_enemy` が作られて戦闘に入ります。`encounter_enemies` が空の場所では通常の敵遭遇は発生しません。

戦闘のHP、ダメージ、勝敗、逃走、ドロップはFastAPI側の通常コードで計算します。OpenAI APIモードでもAIには計算済みの `battle_result` を渡し、AIは描写だけを担当します。戦闘中のchoicesは `攻撃する` / `防御する` / `逃げる` / `敵を観察する` に寄ります。

## 仮エンディング

最小実装として、`古い洞窟` から `魔王城` へ進めます。魔王城で `魔王を探す`、`玉座の間へ進む` などを入力すると魔王の気配を検出し、その後に接近・攻撃すると魔王との戦闘に入ります。

魔王のHPが0になるとサーバーは `game_clear: true` を返し、Godot側の `GameState.game_clear` に保存されます。ゲーム画面にはゲームクリア表示が出て、通常のAI送信は止まります。クリア済みセーブをロードした場合も `game_clear` が復元されます。

## 場所ルール

`server/data/location_rules.json` には、まず次の4つの場所の `location_rules` があります。

- `はじまりの村`
- `霧の森`
- `古い洞窟`
- `魔王城`

各場所は `allowed_topics` / `possible_events` / `danger_level` / `forbidden_events` / `encounter_enemies` を持ちます。`はじまりの村` には村人への暴力行為を扱う場所固有の `state_reactions` もあります。mockモードでも現在地と入力内容に応じた返答を返し、OpenAI APIモードでは該当する場所ルールを `server/prompts/game_master.md` のsystem promptと一緒に入力へ含めます。

## 状態ルール

`server/data/status_rules.json` には次の `player_status` ごとのルールがあります。

- `normal`
- `restrained`
- `imprisoned`
- `fugitive`
- `hostile`
- `combat`
- `dead`

各状態は `description` / `allowed_actions` / `restricted_actions` / `choice_suggestions` / `transition_rules` を持ちます。例えば `imprisoned` では食事、買い物、自由移動は成立せず、謝罪、罰金、弁明、脱獄などの行動に寄ります。`fugitive` では宿屋や店の通常利用ができず、`dead` ではロードややり直し以外の行動は成立しません。
