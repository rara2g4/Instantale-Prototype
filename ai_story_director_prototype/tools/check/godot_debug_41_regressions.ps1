$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_41_regressions.gd" -TestName "regressions-41" -SuccessMarker "AI_STORY_DIRECTOR_41_REGRESSIONS_PASS"
