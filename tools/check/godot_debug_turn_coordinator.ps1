$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") `
    -ScriptPath "res://tools/check/godot_debug_turn_coordinator.gd" `
    -TestName "turn-coordinator" `
    -SuccessMarker "TURN_COORDINATOR_PASS"
