$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_real_story_flow.gd" -TestName "real-story-flow" -SuccessMarker "AI_STORY_DIRECTOR_REAL_STORY_FLOW_PASS"
