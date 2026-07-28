$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") `
    -ScriptPath "res://tools/check/godot_debug_request_cancel.gd" `
    -TestName "request-cancel" `
    -SuccessMarker "REQUEST_CANCEL_PASS"
