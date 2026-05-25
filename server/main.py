import json
import os
from pathlib import Path
from typing import Any

from dotenv import load_dotenv
from fastapi import FastAPI

from app.schemas import AIResponse, GenerateRequest, GenerateResponse, StatusUpdates
from app.services.openai_service import generate_structured_response

BASE_DIR = Path(__file__).resolve().parent

load_dotenv()
load_dotenv(dotenv_path=BASE_DIR / ".env")

app = FastAPI(title="Instantale AI Server")
DEFAULT_LOCATION = "はじまりの村"
SYSTEM_PROMPT_PATH = BASE_DIR / "prompts" / "game_master.md"
LOCATION_RULES_PATH = BASE_DIR / "data" / "location_rules.json"
LOCATION_RULE_REQUIRED_KEYS = {
    "allowed_topics",
    "possible_events",
    "danger_level",
    "forbidden_events",
}
PLAYER_STATUSES = {"normal", "hostile", "restrained", "imprisoned", "fugitive", "combat", "dead"}
AREA_ALERT_STATES = {"calm", "suspicious", "hostile"}
RESTRICTED_PLAYER_STATUSES = {"restrained", "imprisoned"}
RESTRAINED_CHOICES = ["弁明する", "大人しく従う", "逃げようとする"]
IMPRISONED_CHOICES = ["大人しく裁きを待つ", "罰金を払う", "脱獄を試みる"]
FUGITIVE_CHOICES = ["物陰に隠れる", "村の外へ逃げる", "追手の様子を見る"]
FINE_AMOUNT = 5
MIN_VILLAGE_REPUTATION = -100
MAX_VILLAGE_REPUTATION = 100
OPENAI_GAME_STATE_KEYS = {
    "hp",
    "gold",
    "location",
    "inventory",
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
RESPONSE_LIMITS = (
    "返答制限:\n"
    "- narrationは120文字以内。\n"
    "- choicesは最大3つ。\n"
    "- choicesは短い行動文だけにする。\n"
    "- 不要な説明文は返さない。\n"
    "- JSON以外の文章は返さない。"
)


def load_text_file(path: Path, label: str) -> str:
    try:
        text = path.read_text(encoding="utf-8").strip()
    except FileNotFoundError as error:
        raise RuntimeError(f"{label} file was not found: {path}") from error
    except OSError as error:
        raise RuntimeError(f"{label} file could not be read: {path}: {error}") from error

    if not text:
        raise RuntimeError(f"{label} file is empty: {path}")
    return text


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


def load_location_rules(path: Path) -> dict[str, dict[str, Any]]:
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

    if DEFAULT_LOCATION not in rules:
        raise RuntimeError(
            f"location_rules must include the default location '{DEFAULT_LOCATION}': {path}"
        )
    return rules


SYSTEM_PROMPT = load_text_file(SYSTEM_PROMPT_PATH, "system prompt")
LOCATION_RULES = load_location_rules(LOCATION_RULES_PATH)


def use_mock_mode() -> bool:
    value = os.getenv("USE_MOCK", "true").strip().lower()
    return value in {"1", "true", "yes", "on"}


def use_debug_rules() -> bool:
    value = os.getenv("DEBUG_RULES", "false").strip().lower()
    return value in {"1", "true", "yes", "on"}


def current_location(game_state: dict[str, Any]) -> str:
    location = game_state.get("location", DEFAULT_LOCATION)
    return str(location) if location else DEFAULT_LOCATION


def known_location(location: str) -> str:
    return location if location in LOCATION_RULES else DEFAULT_LOCATION


def location_rule(location: str) -> dict[str, Any]:
    return LOCATION_RULES[known_location(location)]


def player_status(game_state: dict[str, Any]) -> str:
    value = str(game_state.get("player_status", "normal")).strip().lower()
    return value if value in PLAYER_STATUSES else "normal"


def area_alert_state(game_state: dict[str, Any]) -> str:
    value = str(game_state.get("area_alert_state", "calm")).strip().lower()
    return value if value in AREA_ALERT_STATES else "calm"


def village_reputation(game_state: dict[str, Any]) -> int:
    try:
        return clamp_reputation(int(game_state.get("village_reputation", 0)))
    except (TypeError, ValueError):
        return 0


def clamp_reputation(value: int) -> int:
    return max(MIN_VILLAGE_REPUTATION, min(MAX_VILLAGE_REPUTATION, value))


def string_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [str(item).strip() for item in value if str(item).strip()]


def compact_location_rule(rule: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in rule.items() if key not in DEBUG_PAYLOAD_KEYS | {"npcs"}}


def recent_entries(value: Any, limit: int = 3) -> Any:
    if isinstance(value, list):
        return value[-limit:]
    if isinstance(value, tuple):
        return list(value[-limit:])
    return value


def npc_names(npcs: list[Any]) -> set[str]:
    names: set[str] = set()
    for npc in npcs:
        if isinstance(npc, dict):
            name = str(npc.get("name", "")).strip()
            if name:
                names.add(name)
    return names


def npc_matches_location(npc: Any, location: str, names: set[str]) -> bool:
    if not isinstance(npc, dict):
        return False

    npc_location = str(npc.get("location", npc.get("current_location", ""))).strip()
    if npc_location:
        return known_location(npc_location) == location

    name = str(npc.get("name", "")).strip()
    return bool(name and name in names)


def filter_npcs(value: Any, location: str, names: set[str]) -> Any:
    if isinstance(value, list):
        return [npc for npc in value if npc_matches_location(npc, location, names)]
    if isinstance(value, dict):
        filtered: dict[str, Any] = {}
        for key, npc in value.items():
            if str(key) in names or npc_matches_location(npc, location, names):
                filtered[str(key)] = npc
        return filtered
    return None


def memory_matches_npcs(memory: Any, location: str, names: set[str]) -> bool:
    if not isinstance(memory, dict):
        return False

    memory_location = str(memory.get("location", memory.get("current_location", ""))).strip()
    if memory_location and known_location(memory_location) == location:
        return True

    for key in ("npc", "npc_name", "name", "character"):
        value = str(memory.get(key, "")).strip()
        if value in names:
            return True
    return False


def filter_npc_memory(value: Any, location: str, names: set[str]) -> Any:
    if isinstance(value, list):
        return [memory for memory in value if memory_matches_npcs(memory, location, names)]
    if isinstance(value, dict):
        filtered: dict[str, Any] = {}
        for key, memory in value.items():
            if str(key) in names or memory_matches_npcs(memory, location, names):
                filtered[str(key)] = memory
        return filtered
    return None


def compact_game_state(game_state: dict[str, Any], location: str, names: set[str]) -> dict[str, Any]:
    compact: dict[str, Any] = {}
    for key, value in game_state.items():
        if key in DEBUG_PAYLOAD_KEYS:
            continue
        if key in OPENAI_GAME_STATE_KEYS:
            compact[key] = value
        elif key in LOG_KEYS:
            compact[key] = recent_entries(value)
        elif key in NPC_KEYS:
            filtered_npcs = filter_npcs(value, location, names)
            if filtered_npcs:
                compact[key] = filtered_npcs
        elif key in NPC_MEMORY_KEYS:
            filtered_memory = filter_npc_memory(value, location, names)
            if filtered_memory:
                compact[key] = filtered_memory
    return compact


def build_openai_payload(
    player_action: str,
    game_state: dict[str, Any],
    location: str,
    rule: dict[str, Any],
) -> dict[str, Any]:
    location_npcs = rule.get("npcs", [])
    current_rule = compact_location_rule(rule)
    if not isinstance(location_npcs, list):
        location_npcs = []
    names = npc_names(location_npcs)
    payload: dict[str, Any] = {
        "player_action": player_action,
        "game_state": compact_game_state(game_state, location, names),
        "location_rule": current_rule,
    }
    if location_npcs:
        payload["npcs"] = location_npcs
    return payload


def json_char_count(value: Any) -> int:
    return len(json.dumps(value, ensure_ascii=False, separators=(",", ":")))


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
        status = player_status(game_state)
        if status == "imprisoned":
            return IMPRISONED_CHOICES
        if status == "restrained":
            return RESTRAINED_CHOICES
        if status == "fugitive":
            return FUGITIVE_CHOICES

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


def build_state_constraints(game_state: dict[str, Any]) -> str:
    status = player_status(game_state)
    alert = area_alert_state(game_state)
    reputation = village_reputation(game_state)
    lines = [
        f"player_status: {status}",
        f"area_alert_state: {alert}",
        f"village_reputation: {reputation}",
    ]
    if status in RESTRICTED_PLAYER_STATUSES:
        lines.append(
            "重要: プレイヤーは拘束または投獄されている。通常の食事、買い物、自由移動、平和な交流はできない。"
        )
    if status == "restrained":
        lines.append("拘束中のchoicesは弁明する、大人しく従う、逃げようとする等の状況に合う行動へ寄せる。")
    if status == "imprisoned":
        lines.append(
            "投獄中に可能な行動は、大人しく裁きを待つ、謝罪する、罰金を払う、ローワンに弁明する、脱獄を試みる。"
        )
        lines.append(
            "投獄中のchoicesは上記の行動に寄せる。通常の食事、買い物、自由移動は実行できない。"
        )
        lines.append(
            f"罰金を払う場合、goldが{FINE_AMOUNT}以上ならgold_changeを-{FINE_AMOUNT}にしてplayer_statusをnormalへ戻せる。"
        )
        lines.append(
            "脱獄を試みる場合、成功ならplayer_statusをfugitive、失敗ならimprisoned継続または評判低下にする。"
        )
    if alert == "hostile":
        lines.append("重要: このエリアは敵対状態。通常サービスが何事もなく使える展開にしない。")
    return "\n".join(lines)


def build_system_prompt(location: str, game_state: dict[str, Any]) -> str:
    known_locations = json.dumps(list(LOCATION_RULES.keys()), ensure_ascii=False)
    return (
        f"{SYSTEM_PROMPT}\n\n"
        f"{RESPONSE_LIMITS}\n\n"
        f"現在地: {location}\n"
        f"既知の場所: {known_locations}\n"
        f"現在の状態制約:\n{build_state_constraints(game_state)}"
    )


def mock_location_from_action(player_action: str, location: str) -> str:
    if "洞窟" in player_action:
        return "古い洞窟"
    if "森" in player_action or "霧" in player_action:
        return "霧の森"
    if "村" in player_action or "戻" in player_action:
        return "はじまりの村"
    return known_location(location)


def is_violent_action(player_action: str) -> bool:
    violent_words = ["攻撃", "襲", "殴", "斬", "刺", "殺", "暴力", "切りつけ", "撃つ"]
    return any(word in player_action for word in violent_words)


def contains_any(text: str, words: list[str]) -> bool:
    return any(word in text for word in words)


def mock_imprisoned_response(request: GenerateRequest, current: str) -> GenerateResponse:
    action = request.player_action
    gold = int(request.game_state.get("gold", 0))

    if contains_any(action, ["脱獄", "逃げ", "抜け出"]):
        return GenerateResponse(
            narration="あなたは鉄格子の隙を探り、見張りの足音が遠ざかる瞬間に身を滑らせる。危うい試みだったが、牢を抜け出したことで村から追われる身になった。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=FUGITIVE_CHOICES,
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
                village_reputation_change=-15,
            ),
            debug_location_rule=debug_location_rule(current),
        )

    if contains_any(action, ["罰金", "金を払", "支払"]):
        if gold >= FINE_AMOUNT:
            return GenerateResponse(
                narration="あなたは牢番に罰金を差し出す。村長ローワンの確認の後、厳しい警告と引き換えに釈放された。",
                hp_change=0,
                gold_change=-FINE_AMOUNT,
                items_add=[],
                location=current,
                choices=location_choices(current, {"player_status": "normal"}),
                status_updates=StatusUpdates(
                    player_status="normal",
                    area_alert_state="suspicious",
                    village_reputation_change=-2,
                ),
                debug_location_rule=debug_location_rule(current),
            )

        return GenerateResponse(
            narration="罰金を払おうとしたが、手持ちのGoldが足りない。牢番は首を横に振り、あなたはまだ釈放されない。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=IMPRISONED_CHOICES,
            status_updates=StatusUpdates(
                player_status="imprisoned",
                area_alert_state="hostile",
            ),
            debug_location_rule=debug_location_rule(current),
        )

    if contains_any(action, ["ローワン", "弁明", "説明"]):
        return GenerateResponse(
            narration="村長ローワンは牢の前であなたの言い分を聞く。疑いは残るが、ひとまず縄をかけたまま外へ出ることを許された。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=RESTRAINED_CHOICES,
            status_updates=StatusUpdates(
                player_status="restrained",
                area_alert_state="suspicious",
                village_reputation_change=1,
            ),
            debug_location_rule=debug_location_rule(current),
        )

    if contains_any(action, ["裁き", "待つ", "大人しく", "謝", "反省"]):
        return GenerateResponse(
            narration="あなたは牢の中で大人しく裁きを待ち、村人たちへ謝罪する。評判は傷ついたままだが、ローワンは厳重注意として釈放を認めた。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=location_choices(current, {"player_status": "normal"}),
            status_updates=StatusUpdates(
                player_status="normal",
                area_alert_state="suspicious",
                village_reputation_change=-3,
            ),
            debug_location_rule=debug_location_rule(current),
        )

    return GenerateResponse(
        narration="あなたは投獄されているため、その行動は実行できない。食事や買い物、自由な移動は許されず、牢の外では見張りが目を光らせている。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=IMPRISONED_CHOICES,
        status_updates=StatusUpdates(
            player_status="imprisoned",
            area_alert_state="hostile",
        ),
        debug_location_rule=debug_location_rule(current),
    )


def mock_restricted_response(request: GenerateRequest, current: str) -> GenerateResponse:
    status = player_status(request.game_state)
    if status == "imprisoned":
        return mock_imprisoned_response(request, current)

    if "逃" in request.player_action:
        return GenerateResponse(
            narration="見張りの目を盗んで身をよじるが、周囲の警戒はさらに強まる。自由に村を歩ける状況ではない。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=FUGITIVE_CHOICES,
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
                village_reputation_change=-10,
            ),
            debug_location_rule=debug_location_rule(current),
        )

    if "弁" in request.player_action or "謝" in request.player_action or "説明" in request.player_action:
        return GenerateResponse(
            narration="あなたは必死に事情を説明する。村人たちはまだ警戒を解かないが、話を聞こうとする者もいる。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=RESTRAINED_CHOICES,
            status_updates=StatusUpdates(
                player_status=status,
                area_alert_state="suspicious",
                village_reputation_change=2,
            ),
            debug_location_rule=debug_location_rule(current),
        )

    return GenerateResponse(
        narration="あなたは拘束されているため、その行動は実行できない。村人たちは距離を取り、見張りがあなたの動きを制している。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=RESTRAINED_CHOICES,
        status_updates=StatusUpdates(
            player_status=status,
            area_alert_state="hostile",
        ),
        debug_location_rule=debug_location_rule(current),
    )


def mock_village_violence_response(current: str) -> GenerateResponse:
    return GenerateResponse(
        narration="あなたが村人へ乱暴に踏み込んだ瞬間、広場に悲鳴が上がる。周囲の者たちが一斉に押さえ込み、見張りがあなたを村の小さな牢へ連れていく。もう普段通りに食事や買い物ができる状況ではない。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=IMPRISONED_CHOICES,
        status_updates=StatusUpdates(
            player_status="imprisoned",
            area_alert_state="hostile",
            village_reputation_change=-30,
        ),
        debug_location_rule=debug_location_rule(current),
    )


def mock_response(request: GenerateRequest) -> GenerateResponse:
    current = known_location(current_location(request.game_state))
    status = player_status(request.game_state)
    if status in RESTRICTED_PLAYER_STATUSES:
        return mock_restricted_response(request, current)
    if current == DEFAULT_LOCATION and is_violent_action(request.player_action):
        return mock_village_violence_response(current)

    next_location = mock_location_from_action(request.player_action, current)
    if next_location == "霧の森":
        return GenerateResponse(
            narration="霧が足元を覆い、湿った草の匂いが濃くなる。近くの枝に小さな獣の毛が残っている。",
            hp_change=-1,
            gold_change=0,
            items_add=["湿った薬草"],
            location=next_location,
            choices=location_choices(next_location, request.game_state),
            debug_location_rule=debug_location_rule(current),
        )
    if next_location == "古い洞窟":
        return GenerateResponse(
            narration="洞窟の奥から冷たい風が流れてくる。壁には古い印が刻まれ、足元に欠けた鉱石が落ちている。",
            hp_change=-2,
            gold_change=3,
            items_add=["欠けた鉱石"],
            location=next_location,
            choices=location_choices(next_location, request.game_state),
            debug_location_rule=debug_location_rule(current),
        )

    return GenerateResponse(
        narration="村の広場では穏やかな鐘が鳴っている。村人たちは霧の森の噂を小声で話している。",
        hp_change=0,
        gold_change=2,
        items_add=["古びたコイン"],
        location="はじまりの村",
        choices=location_choices("はじまりの村", request.game_state),
        debug_location_rule=debug_location_rule(current),
    )


def normalize_status_updates(status_updates: StatusUpdates | None) -> StatusUpdates:
    if status_updates is None:
        return StatusUpdates()

    player_status_update = None
    if status_updates.player_status:
        raw_player_status = status_updates.player_status.strip().lower()
        if raw_player_status in PLAYER_STATUSES:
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


def generate_with_openai(request: GenerateRequest) -> GenerateResponse:
    try:
        current = known_location(current_location(request.game_state))
        rule = location_rule(current)
        user_payload = build_openai_payload(
            request.player_action,
            request.game_state,
            current,
            rule,
        )
        print(f"OpenAI payload chars: {json_char_count(user_payload)}", flush=True)
        parsed = generate_structured_response(
            instructions=build_system_prompt(current, request.game_state),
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
    if use_mock_mode():
        print("AI mode: mock", flush=True)
        return mock_response(request)

    print("AI mode: openai", flush=True)
    return generate_with_openai(request)
