$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_character_presence.gd" -TestName "character-presence" -SuccessMarker "AI_STORY_DIRECTOR_CHARACTER_PRESENCE_PASS"
