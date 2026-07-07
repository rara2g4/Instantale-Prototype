import os
from pathlib import Path
from typing import Any

from dotenv import load_dotenv
from fastapi import FastAPI

from app.schemas import (
    AIResponse,
    BattleNarrationResponse,
    GenerateRequest,
    GenerateResponse,
    StatusUpdates,
)
from app.repositories.rule_loader import load_enemy_rules, load_location_rules, load_status_rules
from app.services.combat_service import (
    battle_choices,
    current_enemy,
    existing_battle_result,
    int_stat,
    mock_battle_narration,
)
from app.services.encounter_service import (
    current_encounter_state,
    encounter_choices,
    resolve_encounter_action,
)
from app.services.mock_generation_service import (
    MockGenerationConfig,
    generate_mock_battle_response,
    generate_mock_response,
)
from app.services.openai_service import generate_structured_response
from app.services.payload_builder import build_openai_payload, json_char_count
from app.services.prompt_builder import (
    build_battle_narration_prompt,
    build_system_prompt,
    load_system_prompt,
)

BASE_DIR = Path(__file__).resolve().parent

load_dotenv()
load_dotenv(dotenv_path=BASE_DIR / ".env")

app = FastAPI(title="Instantale AI Server")
DEFAULT_LOCATION = "はじまりの村"
SYSTEM_PROMPT_PATH = BASE_DIR / "prompts" / "game_master.md"
LOCATION_RULES_PATH = BASE_DIR / "data" / "location_rules.json"
STATUS_RULES_PATH = BASE_DIR / "data" / "status_rules.json"
ENEMY_RULES_PATH = BASE_DIR / "data" / "enemy_rules.json"
AREA_ALERT_STATES = {"calm", "suspicious", "hostile"}
FINE_AMOUNT = 5
MIN_VILLAGE_REPUTATION = -100
MAX_VILLAGE_REPUTATION = 100


SYSTEM_PROMPT = load_system_prompt(SYSTEM_PROMPT_PATH)
LOCATION_RULES = load_location_rules(LOCATION_RULES_PATH, DEFAULT_LOCATION)
STATUS_RULES = load_status_rules(STATUS_RULES_PATH)
ENEMY_RULES = load_enemy_rules(ENEMY_RULES_PATH)
PLAYER_STATUSES = set(STATUS_RULES.keys())


def use_mock_mode() -> bool:
    value = os.getenv("USE_MOCK", "true").strip().lower()
    return value in {"1", "true", "yes", "on"}


def use_debug_rules() -> bool:
    value = os.getenv("DEBUG_RULES", "false").strip().lower()
    return value in {"1", "true", "yes", "on"}


def mock_generation_config() -> MockGenerationConfig:
    return MockGenerationConfig(
        default_location=DEFAULT_LOCATION,
        location_rules=LOCATION_RULES,
        status_rules=STATUS_RULES,
        enemy_rules=ENEMY_RULES,
        debug_rules_enabled=use_debug_rules(),
        fine_amount=FINE_AMOUNT,
    )


def current_location(game_state: dict[str, Any]) -> str:
    location = game_state.get("location", DEFAULT_LOCATION)
    return str(location) if location else DEFAULT_LOCATION


def known_location(location: str) -> str:
    return location if location in LOCATION_RULES else DEFAULT_LOCATION


def location_rule(location: str) -> dict[str, Any]:
    return LOCATION_RULES[known_location(location)]


def player_status(game_state: dict[str, Any]) -> str:
    value = str(game_state.get("player_status", "normal")).strip().lower()
    if int_stat(game_state, "hp", 1) <= 0:
        return "dead"
    if value != "dead" and current_enemy(game_state) is not None:
        return "combat"
    return value if value in PLAYER_STATUSES else "normal"


def status_rule(status: str) -> dict[str, Any]:
    safe_status = status if status in STATUS_RULES else "normal"
    return STATUS_RULES[safe_status]


def area_alert_state(game_state: dict[str, Any]) -> str:
    value = str(game_state.get("area_alert_state", "calm")).strip().lower()
    return value if value in AREA_ALERT_STATES else "calm"


def village_reputation(game_state: dict[str, Any]) -> int:
    try:
        return clamp_reputation(int(game_state.get("village_reputation", 0)))
    except (TypeError, ValueError):
        return 0


def game_clear(game_state: dict[str, Any]) -> bool:
    return bool(game_state.get("game_clear", False))


def clamp_reputation(value: int) -> int:
    return max(MIN_VILLAGE_REPUTATION, min(MAX_VILLAGE_REPUTATION, value))


def string_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [str(item).strip() for item in value if str(item).strip()]


def choice_limit_for_status(status: str) -> int:
    return 4 if status == "combat" else 3


def status_choices(status: str) -> list[str]:
    return string_list(status_rule(status).get("choice_suggestions", []))[
        : choice_limit_for_status(status)
    ]


def requested_connected_location(player_action: str, location: str) -> str:
    connected_locations = string_list(location_rule(location).get("connected_locations", []))
    for connected_location in connected_locations:
        if connected_location in player_action:
            return connected_location
        if connected_location == "魔王城" and "城" in player_action:
            return connected_location
        if connected_location == "古い洞窟" and "洞窟" in player_action:
            return connected_location
        if connected_location == "霧の森" and ("森" in player_action or "霧" in player_action):
            return connected_location
        if connected_location == "はじまりの村" and "村" in player_action:
            return connected_location
    return ""


def battle_result_response(result: dict[str, Any], narration: str) -> GenerateResponse:
    current = known_location(str(result.get("location", DEFAULT_LOCATION)))
    next_enemy = result.get("current_enemy", None)
    if not isinstance(next_enemy, dict):
        next_enemy = None
    next_encounter = result.get("encounter_state", None)
    if not isinstance(next_encounter, dict):
        next_encounter = None
    next_player_status = str(result.get("player_status", "")) or "normal"
    choice_state = {"player_status": next_player_status}
    if next_encounter:
        choice_state["encounter_state"] = next_encounter

    choices = location_choices(current, choice_state)
    if next_enemy:
        choices = battle_choices()
    elif next_encounter:
        choices = encounter_choices()
    if bool(result.get("game_clear", False)):
        choices = []

    return GenerateResponse(
        narration=narration,
        hp_change=int(result.get("hp_change", 0)),
        gold_change=0,
        items_add=string_list(result.get("items_add", [])),
        location=current,
        choices=choices,
        status_updates=StatusUpdates(
            player_status=next_player_status,
            area_alert_state=str(result.get("area_alert_state", "")) or None,
        ),
        current_enemy=next_enemy,
        encounter_state=next_encounter,
        game_clear=bool(result.get("game_clear", False)),
        debug_location_rule=debug_location_rule(current),
    )


def debug_location_rule(location: str) -> dict[str, Any] | None:
    if not use_debug_rules():
        return None

    safe_location = known_location(location)
    rule = location_rule(safe_location)
    return {
        "location": safe_location,
        "danger_level": str(rule.get("danger_level", "")),
        "allowed_topics": string_list(rule.get("allowed_topics", [])),
        "possible_events": string_list(rule.get("possible_events", [])),
    }


def location_choices(location: str, game_state: dict[str, Any] | None = None) -> list[str]:
    if game_state is not None:
        if (
            current_encounter_state(game_state, ENEMY_RULES, location_rule(location)) is not None
            and current_enemy(game_state) is None
        ):
            return encounter_choices()

        status = player_status(game_state)
        if status != "normal":
            choices = status_choices(status)
            if choices:
                return choices

    rule = location_rule(location)
    possible_events = rule.get("possible_events", [])
    if not isinstance(possible_events, list):
        return ["周囲を見回す", "近くの人に話しかける", "慎重に先へ進む"]

    choices = [str(event).strip() for event in possible_events if str(event).strip()]
    if len(choices) >= 3:
        return choices[:3]

    for fallback_choice in ["周囲を見回す", "来た道を確認する", "慎重に先へ進む"]:
        if len(choices) >= 3:
            break
        if fallback_choice not in choices:
            choices.append(fallback_choice)
    return choices[:3]


def resolve_battle_action(request: GenerateRequest, current: str) -> dict[str, Any] | None:
    if player_status(request.game_state) == "dead" or int_stat(request.game_state, "hp", 0) <= 0:
        return None

    if requested_connected_location(request.player_action, current):
        return None

    enemy = current_enemy(request.game_state)
    if enemy is not None:
        return existing_battle_result(
            player_action=request.player_action,
            game_state=request.game_state,
            current_location=current,
            enemy=enemy,
            enemy_rules=ENEMY_RULES,
        )

    return resolve_encounter_action(
        player_action=request.player_action,
        game_state=request.game_state,
        current_location=current,
        location_rule=location_rule(current),
        enemy_rules=ENEMY_RULES,
    )


def normalize_status_updates(status_updates: StatusUpdates | None) -> StatusUpdates:
    if status_updates is None:
        return StatusUpdates()

    player_status_update = None
    if status_updates.player_status:
        raw_player_status = status_updates.player_status.strip().lower()
        if raw_player_status == "combat":
            # combat is entered only through the fixed battle resolver with a current_enemy.
            player_status_update = None
        elif raw_player_status in PLAYER_STATUSES:
            player_status_update = raw_player_status

    area_alert_update = None
    if status_updates.area_alert_state:
        raw_area_alert = status_updates.area_alert_state.strip().lower()
        if raw_area_alert in AREA_ALERT_STATES:
            area_alert_update = raw_area_alert

    reputation_update = None
    if status_updates.village_reputation is not None:
        reputation_update = clamp_reputation(status_updates.village_reputation)

    reputation_change = status_updates.village_reputation_change or 0
    return StatusUpdates(
        player_status=player_status_update,
        area_alert_state=area_alert_update,
        village_reputation=reputation_update,
        village_reputation_change=reputation_change,
    )


def game_state_after_status_updates(
    game_state: dict[str, Any],
    status_updates: StatusUpdates,
) -> dict[str, Any]:
    updated_state = dict(game_state)
    if status_updates.player_status:
        updated_state["player_status"] = status_updates.player_status
    if status_updates.area_alert_state:
        updated_state["area_alert_state"] = status_updates.area_alert_state
    if status_updates.village_reputation is not None:
        updated_state["village_reputation"] = status_updates.village_reputation
    elif status_updates.village_reputation_change:
        updated_state["village_reputation"] = clamp_reputation(
            village_reputation(game_state) + status_updates.village_reputation_change
        )
    return updated_state


def normalize_choices(
    choices: list[str],
    location: str,
    game_state: dict[str, Any] | None = None,
) -> list[str]:
    if game_state is not None:
        status = player_status(game_state)
        if status != "normal":
            choices_for_status = status_choices(status)
            if choices_for_status:
                return choices_for_status
        if (
            current_encounter_state(game_state, ENEMY_RULES, location_rule(location)) is not None
            and current_enemy(game_state) is None
        ):
            return encounter_choices()

    normalized = [choice.strip() for choice in choices if choice.strip()]
    for fallback_choice in location_choices(location, game_state):
        if len(normalized) >= 3:
            break
        if fallback_choice not in normalized:
            normalized.append(fallback_choice)
    return normalized[:3]


def normalize_response(response: AIResponse, game_state: dict[str, Any]) -> GenerateResponse:
    current = known_location(current_location(game_state))
    location = known_location(response.location or current)
    status_updates = normalize_status_updates(response.status_updates)
    effective_game_state = game_state_after_status_updates(game_state, status_updates)
    return GenerateResponse(
        narration=response.narration,
        hp_change=response.hp_change,
        gold_change=response.gold_change,
        items_add=response.items_add,
        location=location,
        choices=normalize_choices(response.choices, location, effective_game_state),
        status_updates=status_updates,
        debug_location_rule=debug_location_rule(current),
    )


def fallback_response(game_state: dict[str, Any]) -> GenerateResponse:
    return GenerateResponse(
        narration="AI応答を安全に処理できなかったため、何も起きなかった。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=known_location(current_location(game_state)),
        choices=location_choices(current_location(game_state), game_state),
        debug_location_rule=debug_location_rule(current_location(game_state)),
    )


def game_clear_response(game_state: dict[str, Any]) -> GenerateResponse:
    current = known_location(current_location(game_state))
    return GenerateResponse(
        narration="物語は完結しました。魔王は倒れ、試作版の冒険はここで終了です。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=[],
        status_updates=StatusUpdates(player_status="normal"),
        current_enemy=None,
        encounter_state=None,
        game_clear=True,
        debug_location_rule=debug_location_rule(current),
    )


def generate_battle_with_openai(request: GenerateRequest, battle_result: dict[str, Any]) -> GenerateResponse:
    current = known_location(str(battle_result.get("location", current_location(request.game_state))))
    current_status = player_status(request.game_state)
    user_payload = build_openai_payload(
        player_action=request.player_action,
        game_state=request.game_state,
        location=current,
        location_rule=location_rule(current),
        status_rule=status_rule(current_status),
        known_locations=LOCATION_RULES.keys(),
        default_location=DEFAULT_LOCATION,
        battle_result=battle_result,
    )
    try:
        parsed = generate_structured_response(
            instructions=build_battle_narration_prompt(
                system_prompt=SYSTEM_PROMPT,
                location=current,
                player_status=current_status,
                area_alert_state=area_alert_state(request.game_state),
                village_reputation=village_reputation(request.game_state),
                status_rule=status_rule(current_status),
                encounter_state=current_encounter_state(request.game_state, ENEMY_RULES, location_rule(current)),
            ),
            user_payload=user_payload,
            response_model=BattleNarrationResponse,
        )
        if parsed is None:
            print("OpenAI battle narration was empty or unparseable.", flush=True)
            return battle_result_response(battle_result, mock_battle_narration(battle_result))
        return battle_result_response(battle_result, parsed.narration)
    except Exception as error:
        print(f"OpenAI battle narration failed: {error}", flush=True)
        return battle_result_response(battle_result, mock_battle_narration(battle_result))


def generate_with_openai(request: GenerateRequest) -> GenerateResponse:
    try:
        current = known_location(current_location(request.game_state))
        current_status = player_status(request.game_state)
        rule = location_rule(current)
        user_payload = build_openai_payload(
            player_action=request.player_action,
            game_state=request.game_state,
            location=current,
            location_rule=rule,
            status_rule=status_rule(current_status),
            known_locations=LOCATION_RULES.keys(),
            default_location=DEFAULT_LOCATION,
        )
        print(f"OpenAI payload chars: {json_char_count(user_payload)}", flush=True)
        parsed = generate_structured_response(
            instructions=build_system_prompt(
                system_prompt=SYSTEM_PROMPT,
                location=current,
                known_locations=LOCATION_RULES.keys(),
                player_status=current_status,
                area_alert_state=area_alert_state(request.game_state),
                village_reputation=village_reputation(request.game_state),
                status_rule=status_rule(current_status),
                encounter_state=current_encounter_state(request.game_state, ENEMY_RULES, location_rule(current)),
            ),
            user_payload=user_payload,
            response_model=AIResponse,
        )
        if parsed is None:
            print("OpenAI response was empty or unparseable.", flush=True)
            return fallback_response(request.game_state)
        response = normalize_response(parsed, request.game_state)
        print(f"AI narration chars: {len(response.narration)}", flush=True)
        print(f"AI choices count: {len(response.choices)}", flush=True)
        return response
    except Exception as error:
        # APIエラーやJSONスキーマ外の応答があっても、Godot側には安全なJSONを返します。
        print(f"OpenAI request failed: {error}", flush=True)
        return fallback_response(request.game_state)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/generate", response_model=GenerateResponse)
def generate(request: GenerateRequest) -> GenerateResponse:
    print(f"Received player_action: {request.player_action}", flush=True)
    print(
        f"Received game_state keys: {sorted(request.game_state.keys())}",
        flush=True,
    )
    if game_clear(request.game_state):
        return game_clear_response(request.game_state)

    current = known_location(current_location(request.game_state))
    battle_result = resolve_battle_action(request, current)
    if use_mock_mode():
        print("AI mode: mock", flush=True)
        config = mock_generation_config()
        if battle_result is not None:
            return generate_mock_battle_response(battle_result, config)
        return generate_mock_response(request, config)

    print("AI mode: openai", flush=True)
    if battle_result is not None:
        return generate_battle_with_openai(request, battle_result)
    return generate_with_openai(request)
