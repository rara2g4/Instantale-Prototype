$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_high_priority_remaining.gd" -TestName "high-priority-remaining" -SuccessMarker "AI_STORY_DIRECTOR_HIGH_PRIORITY_REMAINING_PASS"
