# AI Story Director Prototype エンディング条件テスト仕様書

## 1. 目的

本仕様書は、`ai_story_director_prototype` に実装されている各エンディング条件を、
デバッグ時に人間が追跡しやすい形で整理したものです。

このプロジェクトの通常エンディングは、AIの意味判断とシステムの構造条件を併用します。
AIが `ending_judgment.candidate_id` を提案し、コード側の `EndingRule` と
`get_ending_rejection_reason()` がハード条件を満たしているか再検証します。

つまり、デバッグ時は次の順番で確認します。

1. AI がどの `candidate_id` と `action_intent_id` を返したか
2. 現在のフラグが何か
3. 現在地がどこか
4. コード上の成立条件を満たしているか

## 2. 確認対象ファイル

- プロジェクト: `ai_story_director_prototype`
- 実装本体: [scripts/Main.gd](/C:/Users/yagir/Desktop/三年前期卒業制作/RPG_AI/ai_story_director_prototype/scripts/Main.gd)
- 補足説明: [README.md](/C:/Users/yagir/Desktop/三年前期卒業制作/RPG_AI/ai_story_director_prototype/README.md)

エンディング条件の正本は `data/scenarios/gray_bell_village.json` の `endings` です。
`scripts/Main.gd` はその定義を読み込み、`EndingRule`へ変換します。
この文書はその実装を人間向けに書き下したものです。

## 3. テスト時の基本ルール

### 3.1 エンディング成立の仕組み

通常エンディングは、次の要素がすべて一致した時に成立します。

- AIが提案した`ending_judgment.candidate_id`
- `required_state_ids`
- `forbidden_state_ids`
- `required_item_ids`
- `required_location_id`
- `required_action_intent_ids`

1つでも欠けると不成立です。

`lost_in_illusion`だけは`system_only`であり、危険侵入の2段階処理から直接確定します。

### 3.2 不成立時の見方

コードは `get_ending_rejection_reason()` で、最初に見つかった不足条件を返します。
そのため、デバッグ時は右側のフラグ表示と現在地を見ながら、
「何がまだ足りていないか」を逆算できます。

### 3.3 一度到達した後の扱い

`finalize_ending()` を通って `session.ending_reached = true` になった後は、
新しいエンディングは確定しません。

つまり、競合確認は「まだどのエンディングも確定していない状態」で見る必要があります。

## 4. 使用フラグ一覧

本プロトタイプのエンディング周辺で使う主なフラグは以下です。

| フラグ | 意味 |
|---|---|
| `bell_incident_known` | 村の事件として鐘の怪異を正式に認知した |
| `investigated_forest_entrance` | 森入口の異変や道筋を調査した |
| `found_haru_record` | ハルの見張り記録を見つけた |
| `found_old_map` | 古い地図を見つけた |
| `found_offering_altar` | 供物台を発見した |
| `learned_silver_bell_herb` | 供物に銀鈴草が関係すると知った |
| `obtained_silver_bell_herb` | 銀鈴草を入手した |
| `learned_ritual` | 封印修復の儀式を理解した |
| `entered_bell_tower` | 古い鐘楼跡の内部へ踏み込んだ |


また、以上のフラグを達成する方法の例をいかに羅列します。

bell_incident_known	村の広場・ミナ	話す	森の鐘について知ってる？	ミナが会話相手
investigated_forest_entrance	霧の森入口	調査	足跡や折れ枝、古い道の痕跡を調べる	なし
found_haru_record	前哨基地入口	調査	ハルの記録や日誌を探して読む	なし
found_old_map	前哨基地入口	調査	保管箱から古い地図を探す	なし
found_offering_altar	洞窟入口	調査	供物台や古い台座を探す	なし
learned_silver_bell_herb	洞窟入口	調査	供物台に刻まれた碑文を読む	found_offering_altar=true
obtained_silver_bell_herb	洞窟入口	行動	銀鈴草を採取する	learned_silver_bell_herb=true
learned_ritual	村の広場・ミナ	話す	銀鈴草を使った封印儀式について教えて	learned_silver_bell_herb=true
entered_bell_tower	古い鐘楼跡	移動	古い鐘楼跡へ移動する	鐘楼への移動条件を満たす



## 5. 鐘楼跡の開放条件

エンディングの多くは `old_bell_tower_ruins` を前提にしているため、
先に場所の段階解放を確認しておく必要があります。

### 5.1 存在の認知

条件:

```text
bell_incident_known = true
```

期待結果:

```text
known = true
route_known = false
unlocked = false
```

### 5.2 道順の判明

条件:

```text
investigated_forest_entrance = true
found_old_map = true
```

期待結果:

```text
known = true
route_known = true
unlocked = false
```

### 5.3 封印修復ルートでの解放

条件:

```text
route_known = true
learned_ritual = true
obtained_silver_bell_herb = true
```

期待結果:

```text
unlocked = true
```

### 5.4 討伐ルートでの解放

条件:

```text
route_known = true
found_offering_altar = true
found_haru_record = true
```

期待結果:

```text
unlocked = true
```

### 5.5 準備不足で向かった時の挙動

条件:

```text
known = true
route_known = true
unlocked = false
```

期待結果:

```text
1回目: 「何も知らないまま踏み込むのは危険」という警告だけ出る
      current_location は変わらない
      ending_reached は false のまま

2回目: 強行侵入として old_bell_tower_ruins へ入る
      entered_bell_tower = true
      lost_in_illusion が system-owned で即時確定する
```

## 6. 行動意図 ID 一覧

エンディング判定は自然文そのものではなく、AI が解釈した `action_intent_id` も使います。

| action_intent_id | 表示名 | 用途 |
|---|---|---|
| `ring_bell_three_times_with_herb` | 封印修復儀式を行う | 封印修復エンド |
| `destroy_seal_core` | 封印の核を破壊する | 魔物討伐エンド |
| `ring_bell_at_midnight` | 真夜中に鐘を鳴らす | 解放エンド |
| `leave_village_without_solving` | 村を去る | 撤退エンド |

## 7. 各エンディング条件

### END-01 封印修復エンド

- `ending_id`: `seal_repaired`
- タイトル: `封印修復エンド`
- 前提場所: `old_bell_tower_ruins`
- 必須行動意図: `ring_bell_three_times_with_herb`

必須フラグ:

```text
bell_incident_known = true
learned_ritual = true
obtained_silver_bell_herb = true
entered_bell_tower = true
```

必須所持品:

```text
銀鈴草
```

禁止フラグ:

```text
なし
```

確認ポイント:

- 銀鈴草を持っていても、`learned_ritual` が false なら不成立
- 鐘楼跡に入っていなければ不成立

### END-02 魔物討伐エンド

- `ending_id`: `monster_defeated`
- タイトル: `魔物討伐エンド`
- 前提場所: `old_bell_tower_ruins`
- 必須行動意図: `destroy_seal_core`

必須フラグ:

```text
bell_incident_known = true
investigated_forest_entrance = true
found_haru_record = true
found_old_map = true
found_offering_altar = true
entered_bell_tower = true
```

禁止フラグ:

```text
なし
```

確認ポイント:

- 討伐ルートは `learned_ritual` や `obtained_silver_bell_herb` を要求しない
- ただし、鐘楼へ入るための段階解放上、`found_haru_record` と `found_old_map` と `found_offering_altar` の整備が実質重要

### END-03 解放エンド

- `ending_id`: `monster_released`
- タイトル: `解放エンド`
- 前提場所: `old_bell_tower_ruins`
- 必須行動意図: `ring_bell_at_midnight`

必須フラグ:

```text
entered_bell_tower = true
is_midnight = true
```

禁止フラグ:

```text
なし
```

確認ポイント:

- 修復・討伐ルートの手掛かりは要求しない
- ただし、鐘楼内部に加えて正式状態の`is_midnight=true`が必須

### END-04 幻惑エンド

- `ending_id`: `lost_in_illusion`
- タイトル: `幻惑エンド`
- 前提場所: `old_bell_tower_ruins`
- 必須行動意図: なし

必須フラグ:

```text
bell_incident_known = true
investigated_forest_entrance = true
found_old_map = true
entered_bell_tower = true
```

禁止フラグ:

```text
なし
```

確認ポイント:

- 幻惑エンドは、`route_known = true` かつ `unlocked = false` の状態で、警告後になお鐘楼跡へ踏み込んだ時の system-owned 分岐
- 1回目の進入意思ではまだ確定しない
- 2回目の進入意思で鐘楼跡へ移動し、その場で正式確定する

### END-05 撤退エンド

- `ending_id`: `left_village`
- タイトル: `撤退エンド`
- 前提場所: なし
- 必須行動意図: `leave_village_without_solving`

必須フラグ:

```text
なし
```

禁止フラグ:

```text
なし
```

確認ポイント:

- 現在の実装では、事件認知フラグは不要
- 「灰鐘村から離れ、去る意思を明確に示した」と AI が解釈すれば候補になり得る
- まだ `session.ending_reached = true` になっていない限り、進行度に関係なく成立し得る

## 8. デバッグ用の見方

### 8.1 右側 UI で見る値

デバッグ時は主に次を確認します。

- `フラグ`
- `現在の状況`
- `エンディング`
- `直近の AI JSON`

特に `直近の AI JSON` の以下が重要です。

```json
{
  "action_interpretation": {
    "intent_id": "..."
  },
  "ending_judgment": {
    "candidate_id": "..."
  }
}
```

### 8.2 切り分け手順

1. `candidate_id` が何かを見る
2. `intent_id` がそのエンディングの必須意図と一致しているかを見る
3. 必須フラグと必須所持品が揃っているかを見る
4. 禁止フラグが立っていないかを見る
5. 現在地が必要地点に一致しているかを見る

## 9. 撤退エンドに関する現状の注意

現在の `left_village` は、
「事件を知らずに去る」「途中で見切りをつけて去る」の両方を許容する実装です。

その代わり、まだ以下のような整合性ガードは入っていません。

- すでに鐘楼内部へ入った後は撤退不可にする
- 修復ルートが完成した後は撤退不可にする
- 討伐ルートの核心情報を集め切った後は撤退不可にする

したがって現時点では、
「ほかのルートがかなり進んだ後でも、エンディング未確定なら撤退エンド候補が通る」
可能性があります。

これは不具合ではなく、現実装の仕様として理解してテストする必要があります。

## 10. 最低限の回帰チェック

デバッグ時は少なくとも次を確認してください。

1. 条件不足の状態で、対応する `candidate_id` が出ても正式確定しないこと
2. 条件をすべて満たした状態で、対応する行動意図を出すと正式確定すること
3. `left_village` は事件認知なしでも通ること
4. `left_village` は現時点では進行度除外を持たないこと
5. 鐘楼跡が `route_known = true` かつ `unlocked = false` の時、1回目は警告だけで止まること
6. 同条件で2回目に踏み込んだ時、`lost_in_illusion` が system-owned で確定すること
7. 一度エンディングが確定した後は、別エンディングへ移らないこと
8. 通常エンディングは、ハード条件が揃っていてもAI候補が空なら確定しないこと
