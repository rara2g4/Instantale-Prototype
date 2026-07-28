$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_unprepared_ending.gd" -TestName "unprepared-ending" -SuccessMarker "AI_STORY_DIRECTOR_UNPREPARED_ENDING_PASS"
