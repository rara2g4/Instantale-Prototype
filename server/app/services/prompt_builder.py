import json
from pathlib import Path
from typing import Any, Iterable

from app.services.payload_builder import compact_status_rule

RESPONSE_LIMITS = (
    "返答制限:\n"
    "- narrationは120文字以内。\n"
    "- choicesは通常は最大3つ。戦闘中だけ最大4つ。\n"
    "- choicesは短い行動文だけにする。\n"
    "- 不要な説明文は返さない。\n"
    "- JSON以外の文章は返さない。"
)


def load_system_prompt(path: Path) -> str:
    try:
        text = path.read_text(encoding="utf-8").strip()
    except FileNotFoundError as error:
        raise RuntimeError(f"system prompt file was not found: {path}") from error
    except OSError as error:
        raise RuntimeError(f"system prompt file could not be read: {path}: {error}") from error

    if not text:
        raise RuntimeError(f"system prompt file is empty: {path}")
    return text


def build_state_constraints(
    *,
    player_status: str,
    area_alert_state: str,
    village_reputation: int,
    status_rule: dict[str, Any],
    encounter_state: dict[str, Any] | None,
) -> str:
    current_status_rule = compact_status_rule(status_rule)
    lines = [
        f"player_status: {player_status}",
        f"area_alert_state: {area_alert_state}",
        f"village_reputation: {village_reputation}",
        "現在のplayer_statusに対応するstatus_rule:",
        json.dumps(current_status_rule, ensure_ascii=False, indent=2),
        "このstatus_ruleのallowed_actions / restricted_actions / transition_rulesを現在の行動制約として扱う。",
    ]
    if encounter_state:
        lines.append("現在のencounter_state:")
        lines.append(json.dumps(encounter_state, ensure_ascii=False, indent=2))
    if area_alert_state == "hostile":
        lines.append("重要: このエリアは敵対状態。通常サービスが何事もなく使える展開にしない。")
    return "\n".join(lines)


def build_system_prompt(
    *,
    system_prompt: str,
    location: str,
    known_locations: Iterable[str],
    player_status: str,
    area_alert_state: str,
    village_reputation: int,
    status_rule: dict[str, Any],
    encounter_state: dict[str, Any] | None,
) -> str:
    known_locations_text = json.dumps(list(known_locations), ensure_ascii=False)
    final_goal_text = (
        "魔王城では魔王との戦闘がこの試作版の最終目的。魔王を戦闘なしに倒さない。\n"
        if location == "魔王城"
        else ""
    )
    return (
        f"{system_prompt}\n\n"
        f"{RESPONSE_LIMITS}\n\n"
        f"現在地: {location}\n"
        f"既知の場所: {known_locations_text}\n"
        f"{final_goal_text}"
        "current_enemyがない場合、AIは攻撃入力だけで戦闘開始や敵HP変更を成立させない。\n"
        "encounter_stateがdetectedの場合のみ、接近・攻撃・挑発などで戦闘開始の前段階として扱う。\n"
        "現在の状態制約:\n"
        f"{build_state_constraints(
            player_status=player_status,
            area_alert_state=area_alert_state,
            village_reputation=village_reputation,
            status_rule=status_rule,
            encounter_state=encounter_state,
        )}"
    )


def build_battle_narration_prompt(
    *,
    system_prompt: str,
    location: str,
    player_status: str,
    area_alert_state: str,
    village_reputation: int,
    status_rule: dict[str, Any],
    encounter_state: dict[str, Any] | None,
) -> str:
    return (
        f"{system_prompt}\n\n"
        "戦闘または遭遇結果の描写だけを返してください。\n"
        "HP、ダメージ、敵HP、勝敗、報酬、状態遷移はbattle_resultにある計算済み結果を必ず守ってください。\n"
        "AIが追加で敵を倒したり、プレイヤーを即死させたり、HPや報酬を変更してはいけません。\n"
        f"{RESPONSE_LIMITS}\n\n"
        f"現在地: {location}\n"
        "現在の状態制約:\n"
        f"{build_state_constraints(
            player_status=player_status,
            area_alert_state=area_alert_state,
            village_reputation=village_reputation,
            status_rule=status_rule,
            encounter_state=encounter_state,
        )}"
    )
