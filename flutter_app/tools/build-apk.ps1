$ErrorActionPreference = 'Stop'
$taskProject = Split-Path $PSScriptRoot -Parent
$taskRepository = Split-Path $taskProject -Parent
$taskCreatedAlias = $null
$taskFlutter = Get-Command flutter -ErrorAction SilentlyContinue
try {
    if ($taskFlutter) {
        $taskFlutterPath = $taskFlutter.Source
        Push-Location $taskProject
    } else {
        $taskSdk = Join-Path $taskRepository '.tooling\flutter\bin\flutter.bat'
        if (-not (Test-Path -LiteralPath $taskSdk)) { throw 'Install Flutter and add it to PATH before building.' }
        $taskDrive = @('Y','X','W','V','U','T','S','R','Q') | Where-Object { -not (Test-Path "${_}:\") } | Select-Object -First 1
        if (-not $taskDrive) { throw 'No free drive alias available.' }
        & subst "${taskDrive}:" $taskRepository
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the temporary build path.' }
        $taskCreatedAlias = $taskDrive
        $taskFlutterPath = "${taskDrive}:\.tooling\flutter\bin\flutter.bat"
        Push-Location "${taskDrive}:\flutter_app"
    }
    & $taskFlutterPath pub get
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    & $taskFlutterPath analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Analysis failed.' }
    & $taskFlutterPath test --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }
    & $taskFlutterPath build apk --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'APK build failed.' }
    $taskOutput = Join-Path $taskRepository 'artifacts'
    New-Item -ItemType Directory -Force -Path $taskOutput | Out-Null
    Copy-Item -LiteralPath (Join-Path $taskProject 'build\app\outputs\flutter-apk\app-release.apk') -Destination (Join-Path $taskOutput 'MyRoutine-Flutter.apk')
    Write-Output (Join-Path $taskOutput 'MyRoutine-Flutter.apk')
} finally {
    Pop-Location -ErrorAction SilentlyContinue
    if ($taskCreatedAlias) { & subst "${taskCreatedAlias}:" /D }
}
