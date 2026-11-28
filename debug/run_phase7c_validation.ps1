param(
	[Parameter(Mandatory = $true)]
	[string]$GodotExecutable,
	[string]$ProjectPath = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $GodotExecutable -PathType Leaf)) {
	Write-Output "PHASE7C_RESULT=FAIL | Godot executable not found: $GodotExecutable"
	exit 1
}

$projectFile = Join-Path $ProjectPath 'project.godot'
if (-not (Test-Path -LiteralPath $projectFile -PathType Leaf)) {
	Write-Output "PHASE7C_RESULT=FAIL | Godot project not found: $projectFile"
	exit 1
}

$projectText = Get-Content -LiteralPath $projectFile -Raw
$projectNameMatch = [regex]::Match($projectText, '(?m)^config/name="([^"]+)"')
if (-not $projectNameMatch.Success) {
	Write-Output "PHASE7C_RESULT=FAIL | Could not resolve config/name from $projectFile"
	exit 1
}
$mainSceneMatch = [regex]::Match($projectText, '(?m)^run/main_scene="[^"]+"')
if (-not $mainSceneMatch.Success) {
	Write-Output "PHASE7C_RESULT=FAIL | Could not resolve run/main_scene from $projectFile"
	exit 1
}

$logPath = Join-Path $env:APPDATA (
	'Godot\app_userdata\{0}\logs\phase7c_validation.log' -f $projectNameMatch.Groups[1].Value
)
$startedAt = [DateTime]::UtcNow
$runnerProjectText = [regex]::Replace(
	$projectText,
	'(?m)^run/main_scene="[^"]+"',
	'run/main_scene="res://debug/phase7c_test_runner.tscn"',
	1
)
$utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
$configurationRestored = $false

try {
	[System.IO.File]::WriteAllText($projectFile, $runnerProjectText, $utf8WithoutBom)
	$godotProcess = Start-Process `
		-FilePath $GodotExecutable `
		-ArgumentList @('--headless', '--path', ('"{0}"' -f $ProjectPath)) `
		-Wait `
		-PassThru
	$godotExitCode = $godotProcess.ExitCode
}
finally {
	$currentProjectText = Get-Content -LiteralPath $projectFile -Raw
	if ($currentProjectText -ceq $runnerProjectText) {
		[System.IO.File]::WriteAllText($projectFile, $projectText, $utf8WithoutBom)
		$configurationRestored = $true
	}
}

if (-not $configurationRestored) {
	Write-Output "PHASE7C_RESULT=FAIL | Project settings changed during validation; main scene was not restored automatically."
	exit 1
}

if (-not (Test-Path -LiteralPath $logPath -PathType Leaf)) {
	Write-Output "PHASE7C_RESULT=FAIL | Validator did not write its result log: $logPath"
	exit 1
}

$log = Get-Item -LiteralPath $logPath
if ($log.LastWriteTimeUtc -lt $startedAt) {
	Write-Output "PHASE7C_RESULT=FAIL | Validator result log is stale: $logPath"
	exit 1
}

$resultLine = (Get-Content -LiteralPath $logPath -Raw).Trim()
Write-Output $resultLine

if ($resultLine.StartsWith('PHASE7C_RESULT=PASS')) {
	if ($godotExitCode -ne 0) {
		Write-Output "PHASE7C_RESULT=FAIL | Godot exited with code $godotExitCode after reporting PASS."
		exit 1
	}
	exit 0
}

if ($resultLine.StartsWith('PHASE7C_RESULT=FAIL')) {
	exit 1
}

Write-Output "PHASE7C_RESULT=FAIL | Validator wrote an unrecognized result: $resultLine"
exit 1
