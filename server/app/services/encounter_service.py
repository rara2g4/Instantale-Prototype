from typing import Any

from app.services.combat_service import start_battle_result

ENCOUNTER_CHOICES = ["気配の正体を調べる", "武器を構える", "その場を離れる", "そっと様子を見る"]
EXPLORATION_WORDS = ["薬草", "探", "調べ", "足跡", "周囲", "探索", "見る", "観察", "様子", "奥", "玉座", "進", "対峙"]
ENCOUNTER_APPROACH_WORDS = ["攻撃", "武器", "構え", "踏み込", "挑", "近づ", "戦"]
ENCOUNTER_LEAVE_WORDS = ["離れ", "逃げ", "戻", "立ち去"]


def encounter_choices() -> list[str]:
    return ENCOUNTER_CHOICES.copy()


def current_encounter_state(
    game_state: dict[str, Any],
    enemy_rules: dict[str, dict[str, Any]],
    location_rule: dict[str, Any] | None = None,
) -> dict[str, Any] | None:
    encounter = game_state.get("encounter_state", None)
    if not isinstance(encounter, dict):
        return None

    encounter_type = str(encounter.get("type", "")).strip()
    enemy_name = str(encounter.get("enemy_name", "")).strip()
    state = str(encounter.get("state", "")).strip()
    if encounter_type != "enemy_presence" or state != "detected" or enemy_name not in enemy_rules:
        return None
    if location_rule is not None:
        possible_enemy_names = encounter_enemies_for_location(location_rule, enemy_rules)
        if enemy_name not in possible_enemy_names:
            return None

    return {
        "type": "enemy_presence",
        "enemy_name": enemy_name,
        "state": "detected",
    }


def encounter_enemies_for_location(
    location_rule: dict[str, Any],
    enemy_rules: dict[str, dict[str, Any]],
) -> list[str]:
    enemy_names = _string_list(location_rule.get("encounter_enemies", []))
    return [enemy_name for enemy_name in enemy_names if enemy_name in enemy_rules]


def encounter_state_for_enemy(enemy_name: str) -> dict[str, str]:
    return {
        "type": "enemy_presence",
        "enemy_name": enemy_name,
        "state": "detected",
    }


def requested_enemy_name(
    player_action: str,
    current_location: str,
    possible_enemies: list[str],
) -> str:
    for enemy_name in possible_enemies:
        if enemy_name in player_action:
            return enemy_name

    if current_location == "霧の森" and "小さな魔物" in possible_enemies and "魔物" in player_action:
        return "小さな魔物"
    if current_location == "古い洞窟" and "洞窟ゴブリン" in possible_enemies and (
        "ゴブリン" in player_action or "魔物" in player_action
    ):
        return "洞窟ゴブリン"
    return ""


def is_exploration_action(player_action: str) -> bool:
    return _contains_any(player_action, EXPLORATION_WORDS)


def is_encounter_approach_action(player_action: str) -> bool:
    return _contains_any(player_action, ENCOUNTER_APPROACH_WORDS)


def is_encounter_leave_action(player_action: str) -> bool:
    return _contains_any(player_action, ENCOUNTER_LEAVE_WORDS)


def encounter_detected_result(
    *,
    player_action: str,
    current_location: str,
    enemy_name: str,
    kind: str,
) -> dict[str, Any]:
    return {
        "kind": kind,
        "location": current_location,
        "player_action": player_action,
        "enemy_name": enemy_name,
        "current_enemy": None,
        "encounter_state": encounter_state_for_enemy(enemy_name),
        "hp_change": 0,
        "items_add": [],
        "player_status": "normal",
        "area_alert_state": "",
        "summary": f"{enemy_name}の気配を察知した。",
    }


def encounter_leave_result(
    *,
    player_action: str,
    current_location: str,
    enemy_name: str,
) -> dict[str, Any]:
    return {
        "kind": "encounter_leave",
        "location": current_location,
        "player_action": player_action,
        "enemy_name": enemy_name,
        "current_enemy": None,
        "encounter_state": None,
        "hp_change": 0,
        "items_add": [],
        "player_status": "normal",
        "area_alert_state": "",
        "summary": f"{enemy_name}の気配から距離を取った。",
    }


def no_target_attack_result(
    *,
    player_action: str,
    current_location: str,
    possible_enemy_names: list[str],
) -> dict[str, Any]:
    encounter_state = encounter_state_for_enemy(possible_enemy_names[0]) if possible_enemy_names else None
    return {
        "kind": "no_target_attack",
        "location": current_location,
        "player_action": player_action,
        "enemy_name": possible_enemy_names[0] if possible_enemy_names else "",
        "current_enemy": None,
        "encounter_state": encounter_state,
        "hp_change": 0,
        "items_add": [],
        "player_status": "normal",
        "area_alert_state": "",
        "summary": "敵が確認できない状態で攻撃したため、戦闘には入らない。",
    }


def resolve_encounter_action(
    *,
    player_action: str,
    game_state: dict[str, Any],
    current_location: str,
    location_rule: dict[str, Any],
    enemy_rules: dict[str, dict[str, Any]],
) -> dict[str, Any] | None:
    possible_enemy_names = encounter_enemies_for_location(location_rule, enemy_rules)
    encounter = current_encounter_state(game_state, enemy_rules, location_rule)
    if encounter is not None:
        enemy_name = str(encounter["enemy_name"])
        if is_encounter_leave_action(player_action):
            return encounter_leave_result(
                player_action=player_action,
                current_location=current_location,
                enemy_name=enemy_name,
            )
        if is_encounter_approach_action(player_action):
            return start_battle_result(
                player_action=player_action,
                current_location=current_location,
                enemy_name=enemy_name,
                enemy_rules=enemy_rules,
            )
        return encounter_detected_result(
            player_action=player_action,
            current_location=current_location,
            enemy_name=enemy_name,
            kind="encounter_observe",
        )

    requested_name = requested_enemy_name(player_action, current_location, possible_enemy_names)
    if requested_name:
        return encounter_detected_result(
            player_action=player_action,
            current_location=current_location,
            enemy_name=requested_name,
            kind="encounter_detected",
        )

    if possible_enemy_names and is_exploration_action(player_action):
        return encounter_detected_result(
            player_action=player_action,
            current_location=current_location,
            enemy_name=possible_enemy_names[0],
            kind="encounter_detected",
        )

    if possible_enemy_names and is_encounter_approach_action(player_action):
        return no_target_attack_result(
            player_action=player_action,
            current_location=current_location,
            possible_enemy_names=possible_enemy_names,
        )

    return None


def _contains_any(text: str, words: list[str]) -> bool:
    return any(word in text for word in words)


def _string_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [str(item).strip() for item in value if str(item).strip()]
