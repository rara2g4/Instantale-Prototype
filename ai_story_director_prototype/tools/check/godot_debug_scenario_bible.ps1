$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") `
    -ScriptPath "res://tools/check/godot_debug_scenario_bible.gd" `
    -TestName "scenario-bible-v3" `
    -SuccessMarker "SCENARIO_BIBLE_V3_PASS"
