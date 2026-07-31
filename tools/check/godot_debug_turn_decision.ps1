$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") `
    -ScriptPath "res://tools/check/godot_debug_turn_decision.gd" `
    -TestName "turn-decision" `
    -SuccessMarker "TURN_DECISION_ARCHITECTURE_PASS"
