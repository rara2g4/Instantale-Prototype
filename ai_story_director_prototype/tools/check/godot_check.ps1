$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -TestName "project-check" -SuccessMarker "AI_STORY_DIRECTOR_CHECK_PASS"
