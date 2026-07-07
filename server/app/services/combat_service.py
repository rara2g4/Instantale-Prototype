import random
from typing import Any

BATTLE_ACTION_CHOICES = ["攻撃する", "防御する", "逃げる", "敵を観察する"]
FINAL_BOSS_NAME = "魔王"
PLAYER_STAT_DEFAULTS = {
    "max_hp": 20,
    "attack": 3,
    "defense": 1,
    "speed": 1,
}


def int_stat(source: dict[str, Any], key: str, default: int) -> int:
    try:
        return int(source.get(key, default))
    except (TypeError, ValueError):
        return default


def battle_choices() -> list[str]:
    return BATTLE_ACTION_CHOICES.copy()


def player_stats(game_state: dict[str, Any]) -> dict[str, int]:
    raw_stats = game_state.get("player_stats", {})
    if not isinstance(raw_stats, dict):
        raw_stats = {}

    stats: dict[str, int] = {}
    for key, default in PLAYER_STAT_DEFAULTS.items():
        stats[key] = max(0, int_stat(raw_stats, key, default))
    stats["max_hp"] = max(1, stats["max_hp"])
    stats["attack"] = max(1, stats["attack"])
    return stats


def current_enemy(game_state: dict[str, Any]) -> dict[str, Any] | None:
    enemy = game_state.get("current_enemy", None)
    if not isinstance(enemy, dict):
        return None

    name = str(enemy.get("name", "")).strip()
    if not name:
        return None

    safe_enemy = {
        "name": name,
        "hp": max(0, int_stat(enemy, "hp", 0)),
        "max_hp": max(1, int_stat(enemy, "max_hp", int_stat(enemy, "hp", 1))),
        "attack": max(0, int_stat(enemy, "attack", 0)),
        "defense": max(0, int_stat(enemy, "defense", 0)),
        "speed": max(0, int_stat(enemy, "speed", 0)),
    }
    return safe_enemy if safe_enemy["hp"] > 0 else None


def enemy_from_rules(enemy_rules: dict[str, dict[str, Any]], enemy_name: str) -> dict[str, Any] | None:
    rule = enemy_rules.get(enemy_name)
    if not isinstance(rule, dict):
        return None

    max_hp = max(1, int_stat(rule, "hp", 1))
    return {
        "name": enemy_name,
        "hp": max_hp,
        "max_hp": max_hp,
        "attack": max(0, int_stat(rule, "attack", 0)),
        "defense": max(0, int_stat(rule, "defense", 0)),
        "speed": max(0, int_stat(rule, "speed", 0)),
    }


def enemy_drop(enemy_rules: dict[str, dict[str, Any]], enemy_name: str) -> list[str]:
    rule = enemy_rules.get(enemy_name, {})
    if not isinstance(rule, dict):
        return []

    drops = _string_list(rule.get("drops", []))
    return drops[:1]


def player_damage_to_enemy(stats: dict[str, int], enemy: dict[str, Any]) -> int:
    return max(1, stats["attack"] - int_stat(enemy, "defense", 0))


def enemy_damage_to_player(stats: dict[str, int], enemy: dict[str, Any], defending: bool = False) -> int:
    damage = max(1, int_stat(enemy, "attack", 0) - stats["defense"])
    if defending:
        return max(1, damage // 2)
    return damage


def escape_chance(stats: dict[str, int], enemy: dict[str, Any]) -> float:
    speed_difference = stats["speed"] - int_stat(enemy, "speed", 0)
    return min(0.8, max(0.2, 0.5 + (speed_difference * 0.1)))


def classify_battle_action(player_action: str) -> str:
    if _contains_any(player_action, ["観察", "調べ", "見る", "様子"]):
        return "observe"
    if _contains_any(player_action, ["防御", "守", "身構"]):
        return "defend"
    if _contains_any(player_action, ["逃", "離脱"]):
        return "escape"
    if _contains_any(player_action, ["攻撃", "殴", "斬", "刺", "撃", "戦"]):
        return "attack"
    return "invalid"


def start_battle_result(
    *,
    player_action: str,
    current_location: str,
    enemy_name: str,
    enemy_rules: dict[str, dict[str, Any]],
) -> dict[str, Any]:
    enemy = enemy_from_rules(enemy_rules, enemy_name)
    if enemy is None:
        return {}

    return {
        "kind": "battle_start",
        "location": current_location,
        "player_action": player_action,
        "enemy_name": enemy_name,
        "current_enemy": enemy,
        "encounter_state": None,
        "hp_change": 0,
        "items_add": [],
        "player_status": "combat",
        "area_alert_state": "",
        "summary": f"{enemy_name}との戦闘が始まった。",
    }


def existing_battle_result(
    *,
    player_action: str,
    game_state: dict[str, Any],
    current_location: str,
    enemy: dict[str, Any],
    enemy_rules: dict[str, dict[str, Any]],
    final_boss_name: str = FINAL_BOSS_NAME,
) -> dict[str, Any]:
    stats = player_stats(game_state)
    action_type = classify_battle_action(player_action)
    enemy_name = str(enemy.get("name", "敵"))
    hp_before = max(0, int(game_state.get("hp", 0)))
    enemy_hp_before = int_stat(enemy, "hp", 0)
    enemy_after = dict(enemy)
    hp_change = 0
    items_add: list[str] = []
    player_status_after = "combat"
    current_enemy_after: dict[str, Any] | None = enemy_after
    is_game_clear = False
    summary = ""

    if action_type == "attack":
        player_damage = player_damage_to_enemy(stats, enemy_after)
        enemy_after["hp"] = max(0, enemy_hp_before - player_damage)
        summary = f"プレイヤーは{enemy_name}に{player_damage}ダメージを与えた。"
        if int_stat(enemy_after, "hp", 0) <= 0:
            current_enemy_after = None
            player_status_after = "normal"
            items_add = enemy_drop(enemy_rules, enemy_name)
            summary += f" {enemy_name}を倒した。"
            if enemy_name == final_boss_name:
                is_game_clear = True
                summary += " 試作版の物語は完結した。"
        else:
            enemy_damage = enemy_damage_to_player(stats, enemy_after)
            hp_change = -enemy_damage
            summary += f" {enemy_name}の反撃で{enemy_damage}ダメージを受けた。"
    elif action_type == "defend":
        enemy_damage = enemy_damage_to_player(stats, enemy_after, True)
        hp_change = -enemy_damage
        summary = f"プレイヤーは防御し、{enemy_name}から{enemy_damage}ダメージを受けた。"
    elif action_type == "escape":
        chance = escape_chance(stats, enemy_after)
        if random.random() < chance:
            current_enemy_after = None
            player_status_after = "normal"
            summary = f"プレイヤーは逃走に成功した。逃走成功率は{int(chance * 100)}%。"
        else:
            enemy_damage = enemy_damage_to_player(stats, enemy_after)
            hp_change = -enemy_damage
            summary = (
                f"プレイヤーは逃走に失敗した。逃走成功率は{int(chance * 100)}%。"
                f" {enemy_name}から{enemy_damage}ダメージを受けた。"
            )
    elif action_type == "observe":
        summary = (
            f"{enemy_name}を観察した。"
            f" 敵HPは{enemy_hp_before}/{int_stat(enemy_after, 'max_hp', enemy_hp_before)}。"
        )
    else:
        summary = "戦闘中のため、その行動は成立しなかった。"

    hp_after = max(0, hp_before + hp_change)
    if hp_after <= 0:
        current_enemy_after = None
        player_status_after = "dead"
        summary += " プレイヤーのHPが0になった。"

    return {
        "kind": action_type,
        "location": current_location,
        "player_action": player_action,
        "enemy_name": enemy_name,
        "enemy_hp_before": enemy_hp_before,
        "enemy_hp_after": int_stat(enemy_after, "hp", 0) if current_enemy_after else 0,
        "current_enemy": current_enemy_after,
        "encounter_state": None,
        "hp_before": hp_before,
        "hp_after": hp_after,
        "hp_change": hp_change,
        "items_add": items_add,
        "player_status": player_status_after,
        "area_alert_state": "",
        "game_clear": is_game_clear,
        "summary": summary,
    }


def mock_battle_narration(result: dict[str, Any]) -> str:
    kind = str(result.get("kind", ""))
    enemy_name = str(result.get("enemy_name", "敵"))
    if bool(result.get("game_clear", False)):
        return "魔王は崩れ落ち、重い闇が晴れていく。あなたの勝利により、この試作版の物語は完結した。"
    if kind == "battle_start":
        return f"{enemy_name}が姿を現し、戦闘が始まった。距離を測りながら、次の一手を選ぶ。"
    if kind == "encounter_detected":
        return f"草むらの奥で低い唸り声がした。足跡から見るに、近くに{enemy_name}が潜んでいるようだ。"
    if kind == "encounter_observe":
        return f"あなたは息を潜めて様子を見る。霧の向こうで{enemy_name}らしき影が動いた。まだ戦闘には入っていない。"
    if kind == "encounter_leave":
        return "あなたは気配から距離を取り、足音を殺してその場を離れた。緊張は残るが、戦闘にはならなかった。"
    if kind == "no_target_attack":
        return "あなたは武器を振るが、敵の姿はまだ見えない。草むらが揺れ、何かの気配だけが残る。"
    if str(result.get("player_status", "")) == "dead":
        return f"{enemy_name}の攻撃を受け、あなたは力尽きた。これ以上行動できない。"
    if str(result.get("player_status", "")) == "normal" and result.get("items_add"):
        reward = ", ".join(_string_list(result.get("items_add", [])))
        return f"あなたの一撃で{enemy_name}は崩れ落ちた。戦利品として{reward}を手に入れた。"
    if kind == "attack":
        return f"あなたの攻撃が{enemy_name}を捉える。敵はまだ倒れず、すぐに反撃してきた。"
    if kind == "defend":
        return f"あなたは身を固めて衝撃を受け流す。痛みはあるが、直撃は避けられた。"
    if kind == "escape":
        if result.get("current_enemy") is None:
            return "あなたは隙を突いて距離を取り、戦闘から離脱した。"
        return f"あなたは逃げようとしたが、{enemy_name}に回り込まれてしまった。"
    if kind == "observe":
        return f"あなたは{enemy_name}の動きを観察する。攻撃の癖と残り体力が少し見えた。"
    return "戦闘中のため、その行動は成立しない。攻撃、防御、逃走、観察のいずれかを選ぶ必要がある。"


def _contains_any(text: str, words: list[str]) -> bool:
    return any(word in text for word in words)


def _string_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [str(item).strip() for item in value if str(item).strip()]
