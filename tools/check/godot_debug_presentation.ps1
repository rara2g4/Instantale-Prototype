$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_presentation.gd" -TestName "presentation" -SuccessMarker "AI_STORY_DIRECTOR_PRESENTATION_PASS"
