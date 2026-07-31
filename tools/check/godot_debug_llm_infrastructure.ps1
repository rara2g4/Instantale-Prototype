$ErrorActionPreference = "Stop"
& (Join-Path $PSScriptRoot "run_godot_test.ps1") `
    -ScriptPath "res://tools/check/godot_debug_llm_infrastructure.gd" `
    -TestName "llm-infrastructure" `
    -SuccessMarker "LLM_INFRASTRUCTURE_PASS"
