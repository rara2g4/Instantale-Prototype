$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_priority_20.gd" -TestName "priority-20" -SuccessMarker "AI_STORY_DIRECTOR_PRIORITY_20_PASS"
