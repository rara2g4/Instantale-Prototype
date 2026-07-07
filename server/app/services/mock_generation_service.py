from dataclasses import dataclass
from typing import Any

from app.schemas import GenerateRequest, GenerateResponse, StatusUpdates
from app.services.combat_service import current_enemy, int_stat, mock_battle_narration
from app.services.encounter_service import current_encounter_state, encounter_choices


@dataclass(frozen=True)
class MockGenerationConfig:
    default_location: str
    location_rules: dict[str, dict[str, Any]]
    status_rules: dict[str, dict[str, Any]]
    enemy_rules: dict[str, dict[str, Any]]
    debug_rules_enabled: bool
    fine_amount: int


def generate_mock_battle_response(
    result: dict[str, Any],
    config: MockGenerationConfig,
) -> GenerateResponse:
    return _battle_result_response(result, mock_battle_narration(result), config)


def generate_mock_response(
    request: GenerateRequest,
    config: MockGenerationConfig,
) -> GenerateResponse:
    current = _known_location(_current_location(request.game_state, config), config)
    status = _player_status(request.game_state, config)
    if status in {"restrained", "imprisoned"}:
        return _mock_restricted_response(request, current, config)
    if status == "fugitive":
        return _mock_fugitive_response(request, current, config)
    if status == "hostile":
        return _mock_hostile_response(request, current, config)
    if status == "combat":
        return _mock_combat_response(request, current, config)
    if status == "dead":
        return _mock_dead_response(current, config)
    if current == config.default_location and _is_violent_action(request.player_action):
        return _mock_village_violence_response(current, config)

    next_location = _mock_location_from_action(request.player_action, current, config)
    if next_location == "霧の森":
        return GenerateResponse(
            narration="霧が足元を覆い、湿った土の匂いが濃くなる。近くの茂みに小さな獣の痕が残っている。",
            hp_change=-1,
            gold_change=0,
            items_add=["湿った薬草"],
            location=next_location,
            choices=_location_choices(next_location, request.game_state, config),
            debug_location_rule=_debug_location_rule(current, config),
        )
    if next_location == "古い洞窟":
        return GenerateResponse(
            narration="洞窟の奥から冷たい風が流れてくる。壁には古い爪痕が刻まれ、足元に欠けた鉱石が落ちている。",
            hp_change=-2,
            gold_change=3,
            items_add=["欠けた鉱石"],
            location=next_location,
            choices=_location_choices(next_location, request.game_state, config),
            debug_location_rule=_debug_location_rule(current, config),
        )
    if next_location == "魔王城":
        return GenerateResponse(
            narration="洞窟の最奥を抜けると、黒い城が崖の上にそびえていた。ここで魔王を倒すことが最終目標だ。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=next_location,
            choices=_location_choices(next_location, request.game_state, config),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="村の広場では穏やかな鐘が鳴っている。村人たちは霧の森の噂を小声で話している。",
        hp_change=0,
        gold_change=2,
        items_add=["古びたコイン"],
        location=config.default_location,
        choices=_location_choices(config.default_location, request.game_state, config),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _battle_result_response(
    result: dict[str, Any],
    narration: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    current = _known_location(str(result.get("location", config.default_location)), config)
    next_enemy = result.get("current_enemy", None)
    if not isinstance(next_enemy, dict):
        next_enemy = None
    next_encounter = result.get("encounter_state", None)
    if not isinstance(next_encounter, dict):
        next_encounter = None
    next_player_status = str(result.get("player_status", "")) or "normal"
    choice_state: dict[str, Any] = {"player_status": next_player_status}
    if next_encounter:
        choice_state["encounter_state"] = next_encounter

    choices = _location_choices(current, choice_state, config)
    if next_enemy:
        choices = ["攻撃する", "防御する", "逃げる", "敵を観察する"]
    elif next_encounter:
        choices = encounter_choices()
    if bool(result.get("game_clear", False)):
        choices = []

    return GenerateResponse(
        narration=narration,
        hp_change=int(result.get("hp_change", 0)),
        gold_change=0,
        items_add=_string_list(result.get("items_add", [])),
        location=current,
        choices=choices,
        status_updates=StatusUpdates(
            player_status=next_player_status,
            area_alert_state=str(result.get("area_alert_state", "")) or None,
        ),
        current_enemy=next_enemy,
        encounter_state=next_encounter,
        game_clear=bool(result.get("game_clear", False)),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_imprisoned_response(
    request: GenerateRequest,
    current: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    action = request.player_action
    gold = int(request.game_state.get("gold", 0))

    if _contains_any(action, ["脱獄", "逃げ", "抜け出"]):
        return GenerateResponse(
            narration="あなたは鉄格子の隙を探り、見張りの足音が遠ざかる瞬間に身を滑らせる。危うい試みだったが、村から追われる身になった。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
                village_reputation_change=-15,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["罰金", "金を払", "支払"]):
        if gold >= config.fine_amount:
            return GenerateResponse(
                narration="あなたは番人に罰金を差し出す。村長ローワンの確認の後、厳しい警告と引き換えに釈放された。",
                hp_change=0,
                gold_change=-config.fine_amount,
                items_add=[],
                location=current,
                choices=_location_choices(current, {"player_status": "normal"}, config),
                status_updates=StatusUpdates(
                    player_status="normal",
                    area_alert_state="suspicious",
                    village_reputation_change=-2,
                ),
                debug_location_rule=_debug_location_rule(current, config),
            )

        return GenerateResponse(
            narration="罰金を払おうとしたが、手持ちのGoldが足りない。番人は首を横に振り、あなたはまだ釈放されない。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("imprisoned", config),
            status_updates=StatusUpdates(
                player_status="imprisoned",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["ローワン", "弁明", "説明"]):
        return GenerateResponse(
            narration="村長ローワンは牢の前であなたの言葉を聞く。疑いは残るが、ひとまず縄をかけたまま外へ出ることを許された。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("restrained", config),
            status_updates=StatusUpdates(
                player_status="restrained",
                area_alert_state="suspicious",
                village_reputation_change=1,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["裁き", "待つ", "大人しく", "謝", "反省"]):
        return GenerateResponse(
            narration="あなたは牢の中で大人しく裁きを待ち、村人たちへ謝罪する。評判は傷ついたままだが、ローワンは厳重注意として釈放を認めた。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_location_choices(current, {"player_status": "normal"}, config),
            status_updates=StatusUpdates(
                player_status="normal",
                area_alert_state="suspicious",
                village_reputation_change=-3,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="あなたは投獄されているため、その行動は実行できない。食事や買い物、自由な移動は許されず、牢の外では見張りが目を光らせている。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("imprisoned", config),
        status_updates=StatusUpdates(
            player_status="imprisoned",
            area_alert_state="hostile",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_restricted_response(
    request: GenerateRequest,
    current: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    status = _player_status(request.game_state, config)
    if status == "imprisoned":
        return _mock_imprisoned_response(request, current, config)

    if "逃" in request.player_action:
        return GenerateResponse(
            narration="見張りの目を盗んで身をよじるが、包囲の警戒はさらに強まる。自由に村を歩ける状況ではない。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
                village_reputation_change=-10,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if "弁" in request.player_action or "謝" in request.player_action or "説明" in request.player_action:
        return GenerateResponse(
            narration="あなたは必死に事情を説明する。村人たちはまだ警戒を解かないが、話を聞こうとする者もいる。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("restrained", config),
            status_updates=StatusUpdates(
                player_status=status,
                area_alert_state="suspicious",
                village_reputation_change=2,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="あなたは拘束されているため、その行動は実行できない。村人たちは距離を取り、見張りがあなたの動きを制している。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("restrained", config),
        status_updates=StatusUpdates(
            player_status=status,
            area_alert_state="hostile",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_fugitive_response(
    request: GenerateRequest,
    current: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    action = request.player_action

    if _contains_any(action, ["投降", "自首", "降参", "謝"]):
        return GenerateResponse(
            narration="あなたは追手の前で手を上げ、抵抗しない意思を示す。逃亡は止まったが、村人たちはまだ警戒している。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("restrained", config),
            status_updates=StatusUpdates(
                player_status="restrained",
                area_alert_state="suspicious",
                village_reputation_change=1,
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["宿屋", "休", "買", "食事", "ごはん", "村人", "広場"]):
        return GenerateResponse(
            narration="あなたは逃亡中のため、その行動は通常通りには成立しない。宿屋や店の人々は戸を閉ざし、追手の視線が村の通りを巡っている。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["森", "村の外", "逃", "離れ"]):
        next_location = "霧の森" if "霧の森" in config.location_rules else current
        return GenerateResponse(
            narration="あなたは人目を避け、村の外へ走る。追手の声は遠ざかるが、逃亡者としての立場は変わらない。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=next_location,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="あなたは逃亡中だ。平然と村の施設を使うことはできず、隠れるか、逃げるか、投降するかを選ばなければならない。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("fugitive", config),
        status_updates=StatusUpdates(
            player_status="fugitive",
            area_alert_state="hostile",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_hostile_response(
    request: GenerateRequest,
    current: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    action = request.player_action

    if _contains_any(action, ["降参", "謝", "弁明", "説明"]):
        return GenerateResponse(
            narration="あなたは敵意を示す手を下ろし、言葉を伝えようとする。包囲の警戒は消えないが、ひとまず拘束されて話を聞かれることになった。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("restrained", config),
            status_updates=StatusUpdates(
                player_status="restrained",
                area_alert_state="suspicious",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if "逃" in action:
        return GenerateResponse(
            narration="あなたは敵意を向ける相手から距離を取り、その場を離れようとする。追跡は続き、逃亡者として扱われる。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _is_violent_action(action):
        return GenerateResponse(
            narration="敵対的な空気が一気に戦闘へ変わる。相手は身構え、あなたも目の前の危機に対処するしかない。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("combat", config),
            status_updates=StatusUpdates(
                player_status="combat",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="周囲は明確に敵対している。買い物や食事を何事もなく行える状況ではなく、降参するか距離を取る必要がある。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("hostile", config),
        status_updates=StatusUpdates(
            player_status="hostile",
            area_alert_state="hostile",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_combat_response(
    request: GenerateRequest,
    current: str,
    config: MockGenerationConfig,
) -> GenerateResponse:
    action = request.player_action

    if "逃" in action:
        return GenerateResponse(
            narration="あなたは攻撃の隙を見て後退し、その場から逃げ出す。戦闘から離脱できたが、追われる立場は続いている。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("fugitive", config),
            status_updates=StatusUpdates(
                player_status="fugitive",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["降参", "謝"]):
        return GenerateResponse(
            narration="あなたは戦う意思がないことを示す。相手は武器を下ろさないまま、あなたを拘束して安全を確認しようとする。",
            hp_change=0,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("restrained", config),
            status_updates=StatusUpdates(
                player_status="restrained",
                area_alert_state="suspicious",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    if _contains_any(action, ["攻撃", "殴", "斬", "刺", "防御", "守", "アイテム"]):
        return GenerateResponse(
            narration="あなたは戦闘に集中する。相手の動きはまだ止まらず、次の一手を選ぶ必要がある。",
            hp_change=-1,
            gold_change=0,
            items_add=[],
            location=current,
            choices=_status_choices("combat", config),
            status_updates=StatusUpdates(
                player_status="combat",
                area_alert_state="hostile",
            ),
            debug_location_rule=_debug_location_rule(current, config),
        )

    return GenerateResponse(
        narration="戦闘中のため、その行動は成立しない。攻撃、防御、逃走、観察など戦闘に関わる行動を選ぶ必要がある。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("combat", config),
        status_updates=StatusUpdates(
            player_status="combat",
            area_alert_state="hostile",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_dead_response(current: str, config: MockGenerationConfig) -> GenerateResponse:
    return GenerateResponse(
        narration="あなたは死亡しているため行動できない。ロードするか、最初からやり直す必要がある。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("dead", config),
        status_updates=StatusUpdates(
            player_status="dead",
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_village_violence_response(current: str, config: MockGenerationConfig) -> GenerateResponse:
    return GenerateResponse(
        narration="あなたが村人へ乱暴に踏み込んだ瞬間、広場に悲鳴が上がる。周囲の者たちが一斉に押さえ込み、見張りがあなたを村の小さな牢へ連れていく。",
        hp_change=0,
        gold_change=0,
        items_add=[],
        location=current,
        choices=_status_choices("imprisoned", config),
        status_updates=StatusUpdates(
            player_status="imprisoned",
            area_alert_state="hostile",
            village_reputation_change=-30,
        ),
        debug_location_rule=_debug_location_rule(current, config),
    )


def _mock_location_from_action(
    player_action: str,
    location: str,
    config: MockGenerationConfig,
) -> str:
    if "魔王城" in player_action or "城" in player_action or "玉座" in player_action:
        if location in {"古い洞窟", "魔王城"}:
            return _known_location("魔王城", config)
        return _known_location(location, config)
    if "洞窟" in player_action:
        return _known_location("古い洞窟", config)
    if "森" in player_action or "霧" in player_action:
        return _known_location("霧の森", config)
    if "村" in player_action or "戻" in player_action:
        return _known_location(config.default_location, config)
    return _known_location(location, config)


def _location_choices(
    location: str,
    game_state: dict[str, Any] | None,
    config: MockGenerationConfig,
) -> list[str]:
    if game_state is not None:
        if (
            current_encounter_state(game_state, config.enemy_rules, _location_rule(location, config)) is not None
            and current_enemy(game_state) is None
        ):
            return encounter_choices()

        status = _player_status(game_state, config)
        if status != "normal":
            choices = _status_choices(status, config)
            if choices:
                return choices

    rule = _location_rule(location, config)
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


def _player_status(game_state: dict[str, Any], config: MockGenerationConfig) -> str:
    value = str(game_state.get("player_status", "normal")).strip().lower()
    if int_stat(game_state, "hp", 1) <= 0:
        return "dead"
    if value != "dead" and current_enemy(game_state) is not None:
        return "combat"
    return value if value in config.status_rules else "normal"


def _status_choices(status: str, config: MockGenerationConfig) -> list[str]:
    return _string_list(_status_rule(status, config).get("choice_suggestions", []))[
        : _choice_limit_for_status(status)
    ]


def _status_rule(status: str, config: MockGenerationConfig) -> dict[str, Any]:
    safe_status = status if status in config.status_rules else "normal"
    return config.status_rules[safe_status]


def _choice_limit_for_status(status: str) -> int:
    return 4 if status == "combat" else 3


def _debug_location_rule(location: str, config: MockGenerationConfig) -> dict[str, Any] | None:
    if not config.debug_rules_enabled:
        return None

    safe_location = _known_location(location, config)
    rule = _location_rule(safe_location, config)
    return {
        "location": safe_location,
        "danger_level": str(rule.get("danger_level", "")),
        "allowed_topics": _string_list(rule.get("allowed_topics", [])),
        "possible_events": _string_list(rule.get("possible_events", [])),
    }


def _location_rule(location: str, config: MockGenerationConfig) -> dict[str, Any]:
    return config.location_rules[_known_location(location, config)]


def _known_location(location: str, config: MockGenerationConfig) -> str:
    return location if location in config.location_rules else config.default_location


def _current_location(game_state: dict[str, Any], config: MockGenerationConfig) -> str:
    location = game_state.get("location", config.default_location)
    return str(location) if location else config.default_location


def _is_violent_action(player_action: str) -> bool:
    violent_words = ["攻撃", "襲", "殴", "斬", "刺", "殺", "暴力", "切りつけ", "撃つ"]
    return any(word in player_action for word in violent_words)


def _contains_any(text: str, words: list[str]) -> bool:
    return any(word in text for word in words)


def _string_list(value: Any) -> list[str]:
    if not isinstance(value, list):
        return []
    return [str(item).strip() for item in value if str(item).strip()]
