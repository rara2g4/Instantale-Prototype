import json
from typing import Any, Iterable

from app.repositories.rule_loader import STATUS_RULE_REQUIRED_KEYS

OPENAI_GAME_STATE_KEYS = {
    "hp",
    "gold",
    "location",
    "inventory",
    "player_stats",
    "current_enemy",
    "encounter_state",
    "game_clear",
    "player_status",
    "area_alert_state",
    "village_reputation",
}
DEBUG_PAYLOAD_KEYS = {"debug", "debug_info", "debug_location_rule", "location_rules"}
LOG_KEYS = {
    "history",
    "logs",
    "past_log",
    "past_logs",
    "recent_logs",
    "action_log",
    "event_log",
    "turn_log",
    "conversation_history",
}
NPC_KEYS = {"npcs", "npc_info", "npc_states"}
NPC_MEMORY_KEYS = {"npc_memory", "npc_memories"}


def json_char_count(value: Any) -> int:
    return len(json.dumps(value, ensure_ascii=False, separators=(",", ":")))


def compact_location_rule(rule: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in rule.items() if key not in DEBUG_PAYLOAD_KEYS | {"npcs"}}


def compact_status_rule(rule: dict[str, Any]) -> dict[str, Any]:
    return {key: rule.get(key) for key in sorted(STATUS_RULE_REQUIRED_KEYS)}


def recent_entries(value: Any, limit: int = 3) -> Any:
    if isinstance(value, list):
        return value[-limit:]
    if isinstance(value, tuple):
        return list(value[-limit:])
    return value


def _known_location(location: str, known_locations: set[str], default_location: str) -> str:
    return location if location in known_locations else default_location


def npc_names(npcs: list[Any]) -> set[str]:
    names: set[str] = set()
    for npc in npcs:
        if isinstance(npc, dict):
            name = str(npc.get("name", "")).strip()
            if name:
                names.add(name)
    return names


def npc_matches_location(
    npc: Any,
    location: str,
    names: set[str],
    known_locations: set[str],
    default_location: str,
) -> bool:
    if not isinstance(npc, dict):
        return False

    npc_location = str(npc.get("location", npc.get("current_location", ""))).strip()
    if npc_location:
        return _known_location(npc_location, known_locations, default_location) == location

    name = str(npc.get("name", "")).strip()
    return bool(name and name in names)


def filter_npcs(
    value: Any,
    location: str,
    names: set[str],
    known_locations: set[str],
    default_location: str,
) -> Any:
    if isinstance(value, list):
        return [
            npc
            for npc in value
            if npc_matches_location(npc, location, names, known_locations, default_location)
        ]
    if isinstance(value, dict):
        filtered: dict[str, Any] = {}
        for key, npc in value.items():
            if str(key) in names or npc_matches_location(
                npc,
                location,
                names,
                known_locations,
                default_location,
            ):
                filtered[str(key)] = npc
        return filtered
    return None


def memory_matches_npcs(
    memory: Any,
    location: str,
    names: set[str],
    known_locations: set[str],
    default_location: str,
) -> bool:
    if not isinstance(memory, dict):
        return False

    memory_location = str(memory.get("location", memory.get("current_location", ""))).strip()
    if memory_location and _known_location(memory_location, known_locations, default_location) == location:
        return True

    for key in ("npc", "npc_name", "name", "character"):
        value = str(memory.get(key, "")).strip()
        if value in names:
            return True
    return False


def filter_npc_memory(
    value: Any,
    location: str,
    names: set[str],
    known_locations: set[str],
    default_location: str,
) -> Any:
    if isinstance(value, list):
        return [
            memory
            for memory in value
            if memory_matches_npcs(memory, location, names, known_locations, default_location)
        ]
    if isinstance(value, dict):
        filtered: dict[str, Any] = {}
        for key, memory in value.items():
            if str(key) in names or memory_matches_npcs(
                memory,
                location,
                names,
                known_locations,
                default_location,
            ):
                filtered[str(key)] = memory
        return filtered
    return None


def compact_game_state(
    game_state: dict[str, Any],
    location: str,
    names: set[str],
    known_locations: set[str],
    default_location: str,
) -> dict[str, Any]:
    compact: dict[str, Any] = {}
    for key, value in game_state.items():
        if key in DEBUG_PAYLOAD_KEYS:
            continue
        if key in OPENAI_GAME_STATE_KEYS:
            compact[key] = value
        elif key in LOG_KEYS:
            compact[key] = recent_entries(value)
        elif key in NPC_KEYS:
            filtered_npcs = filter_npcs(value, location, names, known_locations, default_location)
            if filtered_npcs:
                compact[key] = filtered_npcs
        elif key in NPC_MEMORY_KEYS:
            filtered_memory = filter_npc_memory(
                value,
                location,
                names,
                known_locations,
                default_location,
            )
            if filtered_memory:
                compact[key] = filtered_memory
    return compact


def build_openai_payload(
    *,
    player_action: str,
    game_state: dict[str, Any],
    location: str,
    location_rule: dict[str, Any],
    status_rule: dict[str, Any],
    known_locations: Iterable[str],
    default_location: str,
    battle_result: dict[str, Any] | None = None,
) -> dict[str, Any]:
    location_npcs = location_rule.get("npcs", [])
    current_rule = compact_location_rule(location_rule)
    if not isinstance(location_npcs, list):
        location_npcs = []

    known_location_set = set(known_locations)
    names = npc_names(location_npcs)
    payload: dict[str, Any] = {
        "player_action": player_action,
        "game_state": compact_game_state(
            game_state,
            location,
            names,
            known_location_set,
            default_location,
        ),
        "location_rule": current_rule,
        "status_rule": compact_status_rule(status_rule),
    }
    if location_npcs:
        payload["npcs"] = location_npcs
    if battle_result is not None:
        payload["battle_result"] = battle_result
    return payload
