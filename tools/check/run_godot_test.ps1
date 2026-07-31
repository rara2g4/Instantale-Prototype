param(
    [string]$ScriptPath = "",
    [Parameter(Mandatory = $true)][string]$TestName,
    [Parameter(Mandatory = $true)][string]$SuccessMarker
)

$ErrorActionPreference = "Stop"
if (Get-Variable -Name PSNativeCommandUseErrorActionPreference -ErrorAction SilentlyContinue) {
    $PSNativeCommandUseErrorActionPreference = $false
}

# ==========================================================
# Godotテスト共通ランナー
# 個人PC固有の絶対パスを持たず、各実行に専用ログとセーブ領域を割り当てます。
# ==========================================================

$projectRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

function Resolve-GodotExecutable {
    # ----------------------------------------------------------
    # 優先順:
    # 1. GODOT_EXE環境変数
    # 2. PATH上のgodot/godot4
    # 3. プロジェクト内 tools/godot
    # 4. 既存の一時展開版
    # 5. Downloads内のGodotコンソール版
    # ----------------------------------------------------------

    if ($env:GODOT_EXE -and (Test-Path -LiteralPath $env:GODOT_EXE)) {
        return (Resolve-Path -LiteralPath $env:GODOT_EXE).Path
    }
    foreach ($commandName in @("godot", "godot4")) {
        $command = Get-Command $commandName -ErrorAction SilentlyContinue
        if ($command) {
            return $command.Source
        }
    }
    $projectGodotDirectory = Join-Path $projectRoot "tools\godot"
    if (Test-Path -LiteralPath $projectGodotDirectory) {
        $projectCandidate = Get-ChildItem -LiteralPath $projectGodotDirectory -Filter "Godot*_console.exe" -File -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($projectCandidate) {
            return $projectCandidate.FullName
        }
    }
    $tempCandidate = Get-ChildItem -Path $env:TEMP -Filter "Godot*_console.exe" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($tempCandidate) {
        return $tempCandidate.FullName
    }
    $downloads = Join-Path $env:USERPROFILE "Downloads"
    if (Test-Path -LiteralPath $downloads) {
        $downloadCandidate = Get-ChildItem -LiteralPath $downloads -Filter "Godot*_console.exe" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($downloadCandidate) {
            return $downloadCandidate.FullName
        }
    }
    throw "Godot executable was not found. Set the GODOT_EXE environment variable."
}

$godotExe = Resolve-GodotExecutable
$testLogRoot = Join-Path $projectRoot ".test_logs"
$testUserParent = Join-Path $projectRoot ".test_user"
$testUserRoot = Join-Path $testUserParent "$TestName-$PID"
$logPath = Join-Path $testLogRoot "$TestName-$PID.log"
$previousSaveRoot = $env:AI_STORY_SAVE_ROOT

New-Item -ItemType Directory -Path $testLogRoot -Force | Out-Null
New-Item -ItemType Directory -Path $testUserRoot -Force | Out-Null
$env:AI_STORY_SAVE_ROOT = Join-Path $testUserRoot "saves"

Write-Host "Using Godot: $godotExe"
Write-Host "Project path: $projectRoot"
if ($ScriptPath) {
    Write-Host "Script path: $ScriptPath"
}

try {
    $arguments = @("--headless", "--path", $projectRoot, "--log-file", $logPath)
    if ($ScriptPath) {
        $arguments += @("--script", $ScriptPath)
    }
    else {
        $arguments += "--quit"
    }

    $output = & $godotExe @arguments 2>&1
    $exitCode = $LASTEXITCODE
    $output | ForEach-Object { Write-Host $_ }
    $outputText = $output -join "`n"

    # GodotはスクリプトのParse Errorでも0を返す場合があるため、本文も必ず検査します。
    if ($exitCode -ne 0) {
        throw "$TestName failed with exit code $exitCode"
    }
    if ($outputText -match "SCRIPT ERROR:|Parse Error:|Failed to load script|CrashHandlerException") {
        throw "$TestName reported a Godot script or engine error."
    }
    Write-Host $SuccessMarker
}
finally {
    $env:AI_STORY_SAVE_ROOT = $previousSaveRoot
    Remove-Item -LiteralPath $logPath -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $testUserRoot) {
        $resolvedTestRoot = (Resolve-Path -LiteralPath $testUserRoot).Path
        $resolvedProjectRoot = (Resolve-Path -LiteralPath $projectRoot).Path
        if (-not $resolvedTestRoot.StartsWith($resolvedProjectRoot + [IO.Path]::DirectorySeparatorChar)) {
            throw "Unexpected test cleanup path: $resolvedTestRoot"
        }
        Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
    }
    if (Test-Path -LiteralPath $testLogRoot) {
        $remainingLogs = Get-ChildItem -LiteralPath $testLogRoot -Force -ErrorAction SilentlyContinue
        if (-not $remainingLogs) {
            Remove-Item -LiteralPath $testLogRoot -Force -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path -LiteralPath $testUserParent) {
        $remainingTestUsers = Get-ChildItem -LiteralPath $testUserParent -Force -ErrorAction SilentlyContinue
        if (-not $remainingTestUsers) {
            Remove-Item -LiteralPath $testUserParent -Force -ErrorAction SilentlyContinue
        }
    }
}
