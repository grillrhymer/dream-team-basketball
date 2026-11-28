param(
	[string]$GodotExecutable = 'C:\Users\Starfish\Documents\GodotFolder\Godot_v4.7.2-stable_win64.exe',
	[string]$ProjectPath = ''
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ProjectPath)) {
	$ProjectPath = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
}

if (-not (Test-Path -LiteralPath $GodotExecutable -PathType Leaf)) {
	Write-Output "PHASE7E_RESULT=FAIL | Godot executable not found: $GodotExecutable"
	exit 1
}

$projectFile = Join-Path $ProjectPath 'project.godot'
if (-not (Test-Path -LiteralPath $projectFile -PathType Leaf)) {
	Write-Output "PHASE7E_RESULT=FAIL | Godot project not found: $projectFile"
	exit 1
}

$projectText = Get-Content -LiteralPath $projectFile -Raw
$projectNameMatch = [regex]::Match($projectText, '(?m)^config/name="([^"]+)"')
if (-not $projectNameMatch.Success) {
	Write-Output "PHASE7E_RESULT=FAIL | Could not resolve config/name from $projectFile"
	exit 1
}

$logPath = Join-Path $env:APPDATA (
	'Godot\app_userdata\{0}\logs\phase7e_validation.log' -f $projectNameMatch.Groups[1].Value
)
$startedAt = [DateTime]::UtcNow
$stdoutPath = Join-Path $env:TEMP ('phase7e-' + [guid]::NewGuid().ToString('N') + '.stdout.log')
$stderrPath = Join-Path $env:TEMP ('phase7e-' + [guid]::NewGuid().ToString('N') + '.stderr.log')

try {
	$godotProcess = Start-Process `
		-FilePath $GodotExecutable `
		-ArgumentList @(
			'--headless',
			'--path',
			('"{0}"' -f $ProjectPath),
			'--script',
			'res://debug/phase7e_test_runner.gd'
		) `
		-Wait `
		-NoNewWindow `
		-PassThru `
		-RedirectStandardOutput $stdoutPath `
		-RedirectStandardError $stderrPath

	$stdoutText = Get-Content -LiteralPath $stdoutPath -Raw
	$stderrText = Get-Content -LiteralPath $stderrPath -Raw
	$runtimeText = $stdoutText + "`n" + $stderrText
	$runtimeError = [regex]::Match(
		$runtimeText,
		'(?m)^SCRIPT ERROR: .+$|^ERROR: (?![0-9]+ resources still in use at exit).+$'
	)
	if ($runtimeError.Success) {
		$failureLine = "PHASE7E_RESULT=FAIL | Runtime error: $($runtimeError.Value)"
		Write-Output $failureLine
		exit 1
	}

	if (-not (Test-Path -LiteralPath $logPath -PathType Leaf)) {
		Write-Output "PHASE7E_RESULT=FAIL | Validator did not write its result log: $logPath"
		exit 1
	}
	$log = Get-Item -LiteralPath $logPath
	if ($log.LastWriteTimeUtc -lt $startedAt) {
		Write-Output "PHASE7E_RESULT=FAIL | Validator result log is stale: $logPath"
		exit 1
	}

	$resultMatch = [regex]::Match(
		$stdoutText,
		'(?m)^PHASE7E_RESULT=(PASS|FAIL) \| .+$'
	)
	if (-not $resultMatch.Success) {
		Write-Output "PHASE7E_RESULT=FAIL | Validator wrote no recognized result to stdout."
		exit 1
	}
	Write-Output $resultMatch.Value
	if ($resultMatch.Value.StartsWith('PHASE7E_RESULT=PASS') -and $godotProcess.ExitCode -eq 0) {
		exit 0
	}
	if ($resultMatch.Value.StartsWith('PHASE7E_RESULT=FAIL')) {
		exit 1
	}
	Write-Output "PHASE7E_RESULT=FAIL | Godot exited with code $($godotProcess.ExitCode) after reporting PASS."
	exit 1
}
finally {
	foreach ($temporaryPath in @($stdoutPath, $stderrPath)) {
		if (Test-Path -LiteralPath $temporaryPath) {
			Remove-Item -LiteralPath $temporaryPath
		}
	}
}
