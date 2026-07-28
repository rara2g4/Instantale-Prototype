$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_ending_dropouts.gd" -TestName "ending-dropouts" -SuccessMarker "AI_STORY_DIRECTOR_ENDING_DROPOUT_CHECK_PASS"
