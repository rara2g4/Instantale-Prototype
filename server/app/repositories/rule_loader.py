import json
from pathlib import Path
from typing import Any

LOCATION_RULE_REQUIRED_KEYS = {
    "allowed_topics",
    "possible_events",
    "danger_level",
    "forbidden_events",
}
STATUS_RULE_REQUIRED_KEYS = {
    "description",
    "allowed_actions",
    "restricted_actions",
    "choice_suggestions",
    "transition_rules",
}
ENEMY_RULE_REQUIRED_KEYS = {
    "hp",
    "attack",
    "defense",
    "speed",
    "danger_level",
    "drops",
}
REQUIRED_PLAYER_STATUSES = {
    "normal",
    "restrained",
    "imprisoned",
    "fugitive",
    "hostile",
    "combat",
    "dead",
}


def load_json_file(path: Path, label: str) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise RuntimeError(f"{label} file was not found: {path}") from error
    except json.JSONDecodeError as error:
        raise RuntimeError(
            f"{label} file contains invalid JSON: {path}: "
            f"{error.msg} at line {error.lineno}, column {error.colno}"
        ) from error
    except OSError as error:
        raise RuntimeError(f"{label} file could not be read: {path}: {error}") from error


def load_location_rules(path: Path, default_location: str) -> dict[str, dict[str, Any]]:
    raw_rules = load_json_file(path, "location_rules")
    if not isinstance(raw_rules, dict):
        raise RuntimeError(f"location_rules must be a JSON object: {path}")

    rules: dict[str, dict[str, Any]] = {}
    for location, rule in raw_rules.items():
        location_name = str(location).strip()
        if not location_name:
            raise RuntimeError(f"location_rules contains an empty location name: {path}")
        if not isinstance(rule, dict):
            raise RuntimeError(f"location_rules['{location_name}'] must be an object: {path}")

        missing_keys = LOCATION_RULE_REQUIRED_KEYS - set(rule.keys())
        if missing_keys:
            missing_text = ", ".join(sorted(missing_keys))
            raise RuntimeError(
                f"location_rules['{location_name}'] is missing required keys: {missing_text}"
            )

        rules[location_name] = rule

    if default_location not in rules:
        raise RuntimeError(
            f"location_rules must include the default location '{default_location}': {path}"
        )
    return rules


def load_status_rules(path: Path) -> dict[str, dict[str, Any]]:
    raw_rules = load_json_file(path, "status_rules")
    if not isinstance(raw_rules, dict):
        raise RuntimeError(f"status_rules must be a JSON object: {path}")

    raw_statuses = {str(status).strip().lower() for status in raw_rules.keys()}
    missing_statuses = REQUIRED_PLAYER_STATUSES - raw_statuses
    unknown_statuses = raw_statuses - REQUIRED_PLAYER_STATUSES
    if missing_statuses:
        missing_text = ", ".join(sorted(missing_statuses))
        raise RuntimeError(f"status_rules is missing required statuses: {missing_text}")
    if unknown_statuses:
        unknown_text = ", ".join(sorted(unknown_statuses))
        raise RuntimeError(f"status_rules contains unknown statuses: {unknown_text}")

    rules: dict[str, dict[str, Any]] = {}
    for status, rule in raw_rules.items():
        status_name = str(status).strip().lower()
        if not isinstance(rule, dict):
            raise RuntimeError(f"status_rules['{status_name}'] must be an object: {path}")

        missing_keys = STATUS_RULE_REQUIRED_KEYS - set(rule.keys())
        if missing_keys:
            missing_text = ", ".join(sorted(missing_keys))
            raise RuntimeError(
                f"status_rules['{status_name}'] is missing required keys: {missing_text}"
            )

        for list_key in STATUS_RULE_REQUIRED_KEYS - {"description"}:
            if not isinstance(rule[list_key], list):
                raise RuntimeError(
                    f"status_rules['{status_name}']['{list_key}'] must be an array: {path}"
                )
        rules[status_name] = rule

    return rules


def load_enemy_rules(path: Path) -> dict[str, dict[str, Any]]:
    raw_rules = load_json_file(path, "enemy_rules")
    if not isinstance(raw_rules, dict):
        raise RuntimeError(f"enemy_rules must be a JSON object: {path}")

    rules: dict[str, dict[str, Any]] = {}
    for enemy_name, rule in raw_rules.items():
        safe_name = str(enemy_name).strip()
        if not safe_name:
            raise RuntimeError(f"enemy_rules contains an empty enemy name: {path}")
        if not isinstance(rule, dict):
            raise RuntimeError(f"enemy_rules['{safe_name}'] must be an object: {path}")

        missing_keys = ENEMY_RULE_REQUIRED_KEYS - set(rule.keys())
        if missing_keys:
            missing_text = ", ".join(sorted(missing_keys))
            raise RuntimeError(
                f"enemy_rules['{safe_name}'] is missing required keys: {missing_text}"
            )

        for stat_key in ("hp", "attack", "defense", "speed"):
            try:
                int(rule[stat_key])
            except (TypeError, ValueError) as error:
                raise RuntimeError(
                    f"enemy_rules['{safe_name}']['{stat_key}'] must be an integer: {path}"
                ) from error

        if not isinstance(rule["drops"], list):
            raise RuntimeError(f"enemy_rules['{safe_name}']['drops'] must be an array: {path}")

        rules[safe_name] = rule

    if not rules:
        raise RuntimeError(f"enemy_rules must define at least one enemy: {path}")
    return rules
