param(
	[Parameter(Mandatory = $true)]
	[string]$GodotExecutable,
	[string]$ProjectPath = ''
)

$ErrorActionPreference = 'Stop'

function Set-Phase7DResultLine([string]$Path, [string]$Line) {
	$directory = Split-Path -Parent $Path
	if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
		New-Item -ItemType Directory -Path $directory -Force | Out-Null
	}
	$lines = @()
	if (Test-Path -LiteralPath $Path -PathType Leaf) {
		$lines = [System.IO.File]::ReadAllLines($Path)
	}
	$updated = $false
	for ($index = 0; $index -lt $lines.Count; $index++) {
		if ($lines[$index].StartsWith('PHASE7D_RESULT=')) {
			$lines[$index] = $Line
			$updated = $true
			break
		}
	}
	if (-not $updated) {
		$lines += $Line
	}
	$utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
	[System.IO.File]::WriteAllLines($Path, $lines, $utf8WithoutBom)
}

if ([string]::IsNullOrWhiteSpace($ProjectPath)) {
	$scriptDirectory = $PSScriptRoot
	if ([string]::IsNullOrWhiteSpace($scriptDirectory)) {
		$scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
	}
	$ProjectPath = (Resolve-Path (Join-Path $scriptDirectory '..')).Path
}

if (-not (Test-Path -LiteralPath $GodotExecutable -PathType Leaf)) {
	Write-Output "PHASE7D_RESULT=FAIL | Godot executable not found: $GodotExecutable"
	exit 1
}

$projectFile = Join-Path $ProjectPath 'project.godot'
if (-not (Test-Path -LiteralPath $projectFile -PathType Leaf)) {
	Write-Output "PHASE7D_RESULT=FAIL | Godot project not found: $projectFile"
	exit 1
}

$projectText = Get-Content -LiteralPath $projectFile -Raw
$projectNameMatch = [regex]::Match($projectText, '(?m)^config/name="([^"]+)"')
if (-not $projectNameMatch.Success) {
	Write-Output "PHASE7D_RESULT=FAIL | Could not resolve config/name from $projectFile"
	exit 1
}

$logPath = Join-Path $env:APPDATA (
	'Godot\app_userdata\{0}\logs\phase7d_validation.log' -f $projectNameMatch.Groups[1].Value
)
$startedAt = [DateTime]::UtcNow
$stdoutPath = Join-Path $env:TEMP ('phase7d-' + [guid]::NewGuid().ToString('N') + '.stdout.log')
$stderrPath = Join-Path $env:TEMP ('phase7d-' + [guid]::NewGuid().ToString('N') + '.stderr.log')

try {
	$godotProcess = Start-Process `
		-FilePath $GodotExecutable `
		-ArgumentList @(
			'--headless',
			'--path',
			('"{0}"' -f $ProjectPath),
			'--script',
			'res://debug/phase7d_test_runner.gd'
		) `
		-Wait `
		-NoNewWindow `
		-PassThru `
		-RedirectStandardOutput $stdoutPath `
		-RedirectStandardError $stderrPath

	if (-not (Test-Path -LiteralPath $logPath -PathType Leaf)) {
		$failureLine = "PHASE7D_RESULT=FAIL | Validator did not write its result log: $logPath"
		Set-Phase7DResultLine $logPath $failureLine
		Write-Output $failureLine
		exit 1
	}

	$log = Get-Item -LiteralPath $logPath
	if ($log.LastWriteTimeUtc -lt $startedAt) {
		$failureLine = "PHASE7D_RESULT=FAIL | Validator result log is stale: $logPath"
		Set-Phase7DResultLine $logPath $failureLine
		Write-Output $failureLine
		exit 1
	}

	$logText = Get-Content -LiteralPath $logPath -Raw
	$resultMatch = [regex]::Match($logText, '(?m)^PHASE7D_RESULT=(PASS|FAIL) \| .+$')
	if (-not $resultMatch.Success) {
		$failureLine = "PHASE7D_RESULT=FAIL | Validator wrote an unrecognized result: $logText"
		Set-Phase7DResultLine $logPath $failureLine
		Write-Output $failureLine
		exit 1
	}

	$stdoutText = Get-Content -LiteralPath $stdoutPath -Raw
	$stderrText = Get-Content -LiteralPath $stderrPath -Raw
	$runtimeText = $stdoutText + "`n" + $stderrText
	$runtimeError = [regex]::Match(
		$runtimeText,
		'(?m)^SCRIPT ERROR: .+$|^ERROR: (?![0-9]+ resources still in use at exit).+$'
	)
	if ($runtimeError.Success) {
		$failureLine = "PHASE7D_RESULT=FAIL | Runtime error: $($runtimeError.Value)"
		Set-Phase7DResultLine $logPath $failureLine
		Write-Output $failureLine
		exit 1
	}

	$resultLine = $resultMatch.Value
	Write-Output $resultLine
	if ($resultLine.StartsWith('PHASE7D_RESULT=PASS') -and $godotProcess.ExitCode -eq 0) {
		exit 0
	}
	if ($resultLine.StartsWith('PHASE7D_RESULT=FAIL')) {
		exit 1
	}

	$failureLine = "PHASE7D_RESULT=FAIL | Godot exited with code $($godotProcess.ExitCode) after reporting PASS."
	Set-Phase7DResultLine $logPath $failureLine
	Write-Output $failureLine
	exit 1
}
finally {
	foreach ($temporaryPath in @($stdoutPath, $stderrPath)) {
		if (Test-Path -LiteralPath $temporaryPath) {
			Remove-Item -LiteralPath $temporaryPath
		}
	}
}
