$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_story_guidance.gd" -TestName "story-guidance" -SuccessMarker "AI_STORY_DIRECTOR_STORY_GUIDANCE_PASS"
