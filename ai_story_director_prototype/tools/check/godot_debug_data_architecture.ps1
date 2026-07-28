$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") -ScriptPath "res://tools/check/godot_debug_data_architecture.gd" -TestName "data-architecture" -SuccessMarker "DATA_ARCHITECTURE_CHECK_PASS"
