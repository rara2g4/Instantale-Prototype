# AI Story Director Prototype

このフォルダは、既存の `RPG_AI` とは別思想の新規 Godot プロジェクトです。

既存版:

- システムが story flag と ending 条件を持つ
- AI は演出と補助判定を担当する

今回の新規版:

- 進行判断AIは、自然文を`行動意図 / 成否 / 対象 / 正式効果ID / 使用知識ID / 人物反応 / エンディング候補`へ解釈する
- システムは選ばれた効果IDを外部シナリオ定義へ照合し、正式なフラグ・所持品・移動を反映する
- 正式採用後に、演出AIが`台詞 / 地の文`だけを生成する。演出失敗で進行は巻き戻らない
- システムは`flags / inventory / discovered knowledge IDs / character states / structured memory / transcript / UI通知 / current location / scene position / ending結果`を保持する
- **AIには今回公開してよい場所・行動・結末だけを送り、未成立フラグや将来の契約一覧は送らない**
- つまり`自由な意味解釈と進行判断はAI / 正式効果と整合性はシナリオデータ / 状態反映はシステム / 表現は演出AI`の構成

## フォルダ構成

```text
project-root/
├─ ENDING_TEST_SPEC.md
├─ project.godot
├─ icon.svg
├─ README.md
├─ data/
│  ├─ scenario_schema.json
│  └─ scenarios/
│     └─ gray_bell_village.json
├─ scenes/
│  └─ Main.tscn
├─ scripts/
│  ├─ Main.gd
│  ├─ ScenarioLoader.gd
│  ├─ SaveManager.gd
│  ├─ ContextSelector.gd
│  ├─ TurnDecisionValidator.gd
│  ├─ DynamicWorldValidator.gd
│  ├─ TurnProposalValidator.gd
│  ├─ application/
│  │  └─ TurnCoordinator.gd
│  ├─ domain/
│  │  └─ GameRules.gd
│  └─ infrastructure/
│     └─ llm/
│        ├─ LlmConfig.gd
│        └─ ChatCompletionsClient.gd
└─ tools/
   └─ check/
       ├─ run_godot_test.ps1
       ├─ godot_check.ps1
       ├─ godot_debug_llm_infrastructure.ps1
       ├─ godot_debug_41_regressions.ps1
       └─ その他の個別回帰テスト
```

## API接続層

API接続は`scripts/infrastructure/llm/`へ分離しています。

- `LlmConfig.gd`: `.env`と`.env.local`の読み込み、CLIプロキシ／OpenAIの設定差分
- `ChatCompletionsClient.gd`: HTTPRequest、認証ヘッダー、再試行、中止、応答JSONの抽出
- `TurnCoordinator.gd`: 1ターンの問い合わせ、検証・修復、キャンセル、演出問い合わせへの切り替え
- `GameRules.gd`: 検証済み効果、フラグ、所持品、人物状態、移動、場所解放、エンディングの正式反映
- `Main.gd`: 画面入力、ルール層の呼び出し、結果の表示

接続先を追加・変更する場合は、まず`LlmConfig.gd`へ設定差分を追加します。
HTTPの共通挙動は`ChatCompletionsClient.gd`だけで変更し、画面やゲーム状態から直接HTTPを操作しません。

現在は次の4つの箱へ分けています。

1. `UI`: `Main.gd`。入力と表示を担当
2. `Application`: `TurnCoordinator.gd`。1ターンの処理順と中止を担当
3. `Domain`: `GameRules.gd`。検証済み結果から正式状態を更新
4. `Infrastructure`: `infrastructure/llm/`。CLIプロキシ／OpenAIとの通信を担当

`Main.gd`には既存テスト互換の関数名を残していますが、正式状態の更新本体は`GameRules.gd`へ委譲します。

## 外部シナリオ

灰鐘村固有の世界、人物、場所、状態、手掛かり、物語段階、エンディング条件は、
`data/scenarios/gray_bell_village.json`へ分離しています。

`scripts/Main.gd`は`ScenarioLoader.gd`を通してシナリオを読み込み、実行時クラスへ変換します。
生成AIが将来別シナリオを作る場合も、`data/scenario_schema.json`と同じ契約で出力します。

場所の`known / route_known / unlocked`と危険侵入時の警告・分岐も、
`location_access_rules`としてシナリオ側に定義しています。

### 変更不可シナリオ台帳

シナリオ形式v3では、TRPGのゲームマスター用資料に相当する情報を次のように分離します。

- `truth`: 事件の真相と絶対に変更しない事実。灰鐘村では「ハルは生存している」こともここに含む
- `knowledge_entries`: 手紙、証言、被害例、記録、地図、碑文、儀式、秘密の固定本文
- `core_characters`: 主要人物の秘密ID、根本動機、行動規範、知識範囲
- `generation_policy`: 動的生成が触れてよい範囲と禁止事項

プレイ中に変化するのは、発見済み`knowledge ID`と、人物ごとの`trust / fear / cooperation`です。
秘密、動機、知識本文、キーアイテム、核心場所、エンディング条件はセーブ側から変更できません。
信頼や協力度が低い人物は根拠や確認を求められますが、主要情報を永久に隠して進行不能にはしません。

動的生成は補助人物、補助場所、固定knowledgeに紐づく真実の噂だけを許可します。
補助場所から核心知識やキーアイテムは取得できず、自由文の動的事実、偽の噂、動的サイドイベントは受理しません。

## セーブ・ロード

中央入力欄の`セーブ / ロード`ボタンは`manual_01`スロットを使用します。
正常なAIターン確定後は`autosave`スロットにも保存します。

保存先はGodotの`user://saves/<slot_id>/`です。セーブ形式v2では、
シナリオ原本を内容ハッシュ付きで1回だけ保存し、各ターンは増分チェックポイントとして記録します。
`manifest.json`を最後に置き換えるため、書き込み途中で終了しても直前の正常世代をロードできます。

```text
manifest.json                         現在有効な世代、件数、シナリオハッシュ
scenario_<content-hash>.json          開始時に確定した変更不能なシナリオ原本
checkpoints/checkpoint_<sequence>.json
                                      正式状態、動的世界、長期記憶、ログ差分、監査差分
```

履歴は失わず保存します。50チェックポイントごとに同じ内容を基準点へ圧縮し、
ロード時間とファイル数がターン数に比例して増え続けないようにしています。
UIには直近160件を表示し、AIには直近80件から選んだ短期履歴と、関連する長期記憶だけを渡します。
発見済み知識IDと人物状態も`state_snapshot`へ保存されます。固定の知識本文や人物秘密は
内容ハッシュ付きシナリオ原本から復元されるため、可変セーブデータには複製しません。

## AIコンテキスト選択

`ContextSelector.gd`は、現在地、会話相手、入力中の名前・別名・タグ、関連IDを点数化し、
必要な人物・場所・手掛かりだけを詳細コンテキストへ入れます。

実プレイの進行判断では`build_public_decision_context()`を使います。
送信対象は、現在地の公開描写、現在地にいる会話相手、成立済み状態、所持品、
認知済みの接続先、現在実行できる行動、現在成立し得る結末、関連記憶だけです。

未認知の場所、false状態の全ID、将来の行動ID・エンディングID、シナリオの真相は送りません。
古い巨大JSON経路と`available_context_index`は既存回帰テスト互換用に残していますが、
通常の画面操作からは使用しません。

## 何を試せるか

- 行動種別を `話す / 行動 / 移動 / AI相談` から選ぶ。調査・採取・軽微な動作は`行動`へ統合している
- 自然文を入力する
- 進行判断中に中止した場合は入力文を復元する。正式進行後の演出生成を中止した場合は、確定済みの進行を保持して演出なしでターンを完了する
- AI演出は再試行なし・最大20秒とし、失敗時は代替の物語本文を作らず操作可能な状態へ戻る
- `デバッグ表示`をONにした時だけ、フラグ、場所ID、直近のAI JSONを確認する
- フラグ、所持品、システム記録、現在地、会話相手、エンディング結果が UI へ反映される

## JSON の考え方

進行判断AIには、次の小さなJSONだけを返させます。

```json
{
  "decision_type": "talk",
  "intent_id": "ask_bell_rumor",
  "outcome": "success",
  "target": {"kind": "character", "id": "mina", "label": "ミナ"},
  "effect_ids": ["intent:ask_bell_rumor"],
  "ending_candidate_id": "",
  "evidence": ["鐘の噂"],
  "reason": "ミナへ鐘の噂を尋ねている",
  "needs_clarification": false
}
```

採用後、演出AIへ別の契約で問い合わせます。

```json
{
  "assistant_reply": {
    "speaker": "ミナ",
    "text": "森の奥で鐘のような音がするって、村でも噂になっているよ。"
  },
  "narration": "ミナは声を落とし、霧に沈む森の方角へ目を向けた。"
}
```

重要なのは、次の4段階に分かれていることです。

- AIが入力文の意味と成否を判断し、入力原文の根拠を`evidence`へ引用する
- `TurnDecisionValidator.gd`が現在公開された候補、入力モード、対象、効果、結末を検証する
- システムが`intent_id`に対応するシナリオ定義から正式効果を適用する
- 採用済み結果だけを演出AIが文章化する

通常の正式場所名が一意に分かる移動は、APIを使わずシステムが同じTurnDecisionを作ります。
「近くの家に入る」などは、現在地に定義された`scene_affordances`をAIが選び、
正式な場所を増やさず`scene_position`として保存します。

重要進行は、要約、場所ID、行動ID、関連エンティティID、意味タグを持つ構造化記憶になります。
却下理由は`ui_notifications`と監査履歴へ保存し、次ターンのAIが読む物語ログへは混ぜません。

例えば `old_bell_tower_ruins` の `known / route_known / unlocked` は、AI の文章や気分ではなく、
正式フラグの組み合わせからシステムが同期します。

```text
bell_incident_known
  -> known = true

investigated_forest_entrance + found_old_map
  -> route_known = true

route_known + (
  learned_ritual + obtained_silver_bell_herb
  or
  found_offering_altar + found_haru_record
)
  -> unlocked = true
```

`old_bell_tower_ruins` は `route_known = true` になっただけではまだ安全解放されません。
この段階で向かおうとすると、1回目はシステムが危険警告だけを出して止めます。
それでももう一度踏み込む意思を示した場合は、システム側の不可逆分岐として幻惑エンドへ進みます。

`ai_judgment_required: true`の通常エンディングは、検証済み行動後にAIが示した候補と、コードが評価する
`required_flags / forbidden_flags / required_items / required_location / required_action_intent_ids`
の両方が一致した場合だけ成立します。複数成立時は`priority`が高いものを採用し、
幻惑だけは2回目の危険侵入で確定する`system_only`分岐です。

例外として `left_village` は、事件認知フラグを要求せず、
`leave_village_without_solving` の行動意図だけで成立するようにしています。

## .env

このプロジェクト直下へ `.env` または `.env.local` を置いてください。
`.env.example`を`.env`へコピーし、`AI_PROVIDER`で接続先を切り替えます。

### CLIプロキシ経由

```env
AI_PROVIDER=cli_proxy
CLI_PROXY_API_KEY=placeholder-cli-proxy-api-key
CLI_PROXY_MODEL=gpt-5.4-mini
CLI_PROXY_BASE_URL=http://127.0.0.1:8317
CLI_PROXY_ENDPOINT=/v1/chat/completions
```

### OpenAI APIへ直接接続

```env
AI_PROVIDER=openai
OPENAI_API_KEY=placeholder-openai-api-key
OPENAI_MODEL=gpt-5.6-sol
OPENAI_BASE_URL=https://api.openai.com
OPENAI_ENDPOINT=/v1/chat/completions
```

両方の設定を同じファイルへ書いても構いません。`AI_PROVIDER`で選んだ側だけを使用します。
`.env.local`は`.env`より後に読み込まれるため、手元だけ接続先を変える用途にも使えます。

APIキー入りの`.env`と`.env.local`はGit管理対象外です。配布版ゲームへOpenAI APIキーを
同梱すると利用者に取得されるため、この直接接続はローカル開発用です。一般配布時は、
認証を管理する自前バックエンドまたはCLIプロキシ経由にしてください。

## 起動

Godot エディタでプロジェクト直下の`project.godot`を開いて実行してください。

## ヘッドレス起動確認

```powershell
.\tools\check\godot_check.ps1
```

このスクリプトは新規プロジェクトをヘッドレスで一度起動し、構文エラーや起動時エラーがないか確認します。

API接続層の設定切替とリクエスト形式だけを、実APIを使わず確認:

```powershell
.\tools\check\godot_debug_llm_infrastructure.ps1
```

1ターン進行とリクエスト中止の責務分離を確認:

```powershell
.\tools\check\godot_debug_turn_coordinator.ps1
.\tools\check\godot_debug_request_cancel.ps1
```

ゲームルール層の所有権、所持品同期、正式移動、UI/API非依存を確認:

```powershell
.\tools\check\godot_debug_game_rules.ps1
```

外部シナリオ、コンテキスト選択、セーブ・ロードの統合確認:

```powershell
.\tools\check\godot_debug_data_architecture.ps1
```

41課題の中核回帰確認:

```powershell
.\tools\check\godot_debug_41_regressions.ps1
```

シナリオJSON契約とデモ向け追加課題の回帰確認:

```powershell
.\tools\check\godot_debug_scenario_validation.ps1
.\tools\check\godot_debug_demo_readiness.ps1
.\tools\check\godot_debug_high_priority_remaining.ps1
```

変更不可シナリオ台帳、人物状態、動的場所・噂の境界確認:

```powershell
.\tools\check\godot_debug_scenario_bible.ps1
```

実APIで導入から封印修復まで20ターン進める通し試験:

```powershell
.\tools\check\godot_debug_real_story_flow.ps1
```

APIキーが未設定またはプレースホルダの場合、実通信部分は明示的にスキップされます。

Godotの場所は`GODOT_EXE`、PATH、プロジェクト内の`tools/godot/`、既存一時展開版、Downloadsの順に自動検出します。
プロジェクト内へ置く場合は、Windows版ZIPを展開して`Godot*_console.exe`を`tools/godot/`へ置いてください。このフォルダはGit管理対象外です。
各テストは専用ログと専用セーブ領域を使い、終了時に削除します。

## デバッグ資料

- [DEBUG_TEST_SPEC.md](DEBUG_TEST_SPEC.md)
  - 手動・自動デバッグの総合手順
  - 機能、異常系、保存、UI、性能、実APIの合否基準
- [ENDING_TEST_SPEC.md](ENDING_TEST_SPEC.md)
  - 現在の各エンディング条件
  - 鐘楼跡の開放条件
  - 行動意図 ID
  - 撤退エンドの現仕様上の注意点
- [ISSUE_RESOLUTION.md](ISSUE_RESOLUTION.md)
  - 洗い出した41課題と修正・検証の対応表
- [DEMO_READINESS.md](DEMO_READINESS.md)
  - デモ公開前に追加で見つかった20課題と対応状況

## デモ後の拡張

- 動的人物、動的な正式場所、シナリオ生成は現在のデモ範囲外。既存互換コードはあるが通常ターン経路からは生成しない
- 実APIの100ターン検証はテスト実装済みだが、APIキー未設定環境では自動スキップされる
- 配布版でセーブ改ざんまで防ぐ場合は、セーブデータ署名を追加する
