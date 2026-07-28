# 41課題 修正対応表

この文書は、2026-07-15時点で洗い出した41課題に対する実装結果です。
`完了`はコード修正とヘッドレス回帰確認が済んだ項目、`環境待ち`は実APIキーだけが不足している項目です。

| No. | 課題 | 対応 | 状態 |
|---:|---|---|---|
| 1 | フラグIDとtrueしか検証しない | 行動意図ごとにモード、場所、人物、行動語、許可stateを検証 | 完了 |
| 2 | 所持品・記憶更新が未検証 | item IDを行動定義と照合。記憶は意図、文字数、秘密情報を検証して保存 | 完了 |
| 3 | プロンプトインジェクション | プレイヤー文を非命令と明記し、未知JSON項目と内部メタ出力を拒否 | 完了 |
| 4 | 1ターンで全進行が成立する | 1つの検証済み行動意図が許可する更新だけを採用 | 完了 |
| 5 | 検証前に台詞・summaryが残る | ターン全体を先に検証し、失敗時はAI出力を一切適用しない | 完了 |
| 6 | AI話者を未検証 | 現在地の選択人物、narrator、AI相談へシステムが強制補正 | 完了 |
| 7 | 入力モードを進行判定に使わない | 各行動へallowed_modesを定義。相談は読み取り専用 | 完了 |
| 8 | 移動がAI要求だけで成立する | moveモード、入力内の場所名、接続経路を必須化 | 完了 |
| 9 | 場所間の隣接判定がない | connected_location_idsを双方向検証し、移動時に照合 | 完了 |
| 10 | known=falseでroute_known=true | 読込、ロード、同期の3か所で段階順を保証 | 完了 |
| 11 | 安全侵入でAIが幻惑を提案できる | lost_in_illusionをsystem_only化 | 完了 |
| 12 | AI幻覚の移動で警告を消費する | 正式なmove入力だけが警告処理へ到達 | 完了 |
| 13 | AI ending候補が空だと結末を落とす | AIの意味判断候補とシステムの構造化条件が両方一致した場合だけ確定 | 完了 |
| 14 | 真夜中を正式状態で管理しない | system-ownedのis_midnightと待機行動を追加 | 完了 |
| 15 | 入手フラグと所持品がずれる | state_item_linksのgrant_onceで初回だけ付与し、消費後の復活を防止 | 完了 |
| 16 | 撤退と解決エンドが競合する | 行動・エンディングpriorityで解決行動を優先 | 完了 |
| 17 | 1候補だけ評価し優先順位がない | 全候補を収集してpriority順に確定 | 完了 |
| 18 | AIエピローグを信用する | AI epilogueを破棄し、scenarioのepilogue_guidanceを使用 | 完了 |
| 19 | AI confidenceを信用する | confidenceを正式判定から除外 | 完了 |
| 20 | AI応答スキーマが緩い | 許可ルート項目、型、配列数、文字数をTurnProposalValidatorで検証 | 完了 |
| 21 | API timeout・retryがない | 45秒timeout、応答上限、1回retry、待機時間、構造化エラー結果を追加 | 完了 |
| 22 | 巨大応答とraw本文を保持する | 1MB応答上限、64k提案上限、raw/debug表示を切り詰め | 完了 |
| 23 | セーブ・ロードがない | 内容ハッシュ付きシナリオと原子的な増分チェックポイント形式v2を実装 | 完了 |
| 24 | 未発見秘密・内部メタが漏れる | 必要state、許可話者、禁止語、同一ターン更新後状態を照合してターン拒否 | 完了 |
| 25 | monotonic以外の状態を扱えない | mutation=mutableを実装 | 完了 |
| 26 | enter_unprepared旧別名が残る | 別名を削除し、警告2段階の移動分岐へ統一 | 完了 |
| 27 | 非核心地点はAIが直接開放できる | 全location_updatesを破棄し、scenario条件だけで同期 | 完了 |
| 28 | 手掛かり更新がコードへ直書き | action_intents、state_item_links、access rulesへ外部データ化 | 完了 |
| 29 | 複数人物時の話者をAIが選ぶ | CharacterList選択を正式会話相手へ接続 | 完了 |
| 30 | Main.gdへ責務が集中 | Loader、Save、Context、TurnValidatorへ分離 | 完了 |
| 31 | 固定座標で画面が切れる | 最小900x650で3パネルを重ならず再計算し、固定最小幅を撤廃 | 完了 |
| 32 | 最新ログボタンが追従状態を検知しない | VScrollBarを監視し、過去閲覧時だけボタンを有効化 | 完了 |
| 33 | 場所・人物一覧を操作できない | 場所は移動入力補助、人物は正式選択として接続 | 完了 |
| 34 | 字幕が実装と矛盾する | AI提案・システム検証の説明へ更新 | 完了 |
| 35 | 人物所在テストが古い | 現行シグネチャと所在補正へ更新 | 完了 |
| 36 | findingがあってもテスト成功終了 | finding時quit(1)へ変更 | 完了 |
| 37 | user://logs競合でGodotが落ちる | テストごとの専用log/saveと安全なcleanupを実装 | 完了 |
| 38 | 幻惑テストが内部関数直呼び | requested movementの実経路で2段階を検証 | 完了 |
| 39 | 長時間テストがdebug描画だけ | 大型JSON 240回と相談100ターンの状態不変性を検証 | 完了 |
| 40 | 実APIテストが2ターンだけ | キー存在時の相談100ターンに加え、会話・移動・調査・採取・儀式を含む20ターン通し試験を追加 | 環境待ち |
| 41 | Godot実行パスが個人環境固定 | GODOT_EXE、PATH、一時版、Downloadsから共通解決 | 完了 |

## 主な確認コマンド

```powershell
.\tools\check\godot_check.ps1
.\tools\check\godot_debug_41_regressions.ps1
.\tools\check\godot_debug_data_architecture.ps1
.\tools\check\godot_debug_character_presence.ps1
.\tools\check\godot_debug_unprepared_ending.ps1
.\tools\check\godot_debug_ending_dropouts.ps1
.\tools\check\godot_debug_dynamic.ps1
.\tools\check\godot_debug_idle_stability.ps1
.\tools\check\godot_debug_scenario_validation.ps1
.\tools\check\godot_debug_demo_readiness.ps1
```

実APIだけは`.env`の`CLI_PROXY_API_KEY`がプレースホルダのため、今回の実行ではスキップされました。
