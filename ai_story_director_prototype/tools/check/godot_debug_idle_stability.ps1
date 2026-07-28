$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_idle_stability.gd" -TestName "idle-stability" -SuccessMarker "AI_STORY_DIRECTOR_IDLE_STABILITY_PASS"
