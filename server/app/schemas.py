from typing import Any

from pydantic import BaseModel, Field


class GenerateRequest(BaseModel):
    # Godotから送られてくる自然言語の行動です。
    player_action: str
    # 現在のHPや所持品など。mock/AIどちらのモードでも入力として使います。
    game_state: dict[str, Any]


class StatusUpdates(BaseModel):
    player_status: str | None = None
    area_alert_state: str | None = None
    village_reputation: int | None = None
    village_reputation_change: int = 0


class GenerateResponse(BaseModel):
    narration: str
    hp_change: int
    gold_change: int
    items_add: list[str]
    location: str
    choices: list[str]
    status_updates: StatusUpdates = Field(default_factory=StatusUpdates)
    current_enemy: dict[str, Any] | None = None
    encounter_state: dict[str, Any] | None = None
    game_clear: bool = False
    debug_location_rule: dict[str, Any] | None = None


class AIResponse(BaseModel):
    narration: str
    hp_change: int
    gold_change: int
    items_add: list[str]
    location: str
    choices: list[str]
    status_updates: StatusUpdates = Field(default_factory=StatusUpdates)


class BattleNarrationResponse(BaseModel):
    narration: str
