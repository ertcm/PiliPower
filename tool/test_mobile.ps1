# SPDX-FileCopyrightText: 2026 ertcm
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# See ../LICENSE-MITNC
# Run the same test tree on a Windows Android build host without Visual Studio.
# Only the temporary test project skips the optional native Windows DLL.
[CmdletBinding()]
param([string[]]$Tests = @(), [int]$Concurrency = 4)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$project = $root
if ($env:OS -eq 'Windows_NT') {
    $project = Join-Path $root '.dart_tool/pilipower_test'
    New-Item -ItemType Directory -Path $project -Force | Out-Null
    foreach ($dir in 'lib', 'assets', 'test', 'third_party/canvas_danmaku') {
        robocopy (Join-Path $root $dir) (Join-Path $project $dir) /E /MT:8 /R:1 /W:1 /XJ /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -gt 7) { throw "Cannot prepare $dir." }
    }
    foreach ($file in 'pubspec.lock', 'analysis_options.yaml') {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $project
    }
    $yaml = [IO.File]::ReadAllText((Join-Path $root 'pubspec.yaml'))
    if ($yaml -match '(?m)^hooks:') { throw 'Review the existing native build hooks first.' }
    $yaml += @"

hooks:
  user_defines:
    cnativeapi:
      skip_platforms: [windows]
"@
    [IO.File]::WriteAllText((Join-Path $project 'pubspec.yaml'), $yaml)
}
if (!$Tests.Count) {
    $Tests = @(Get-ChildItem -LiteralPath (Join-Path $root 'test') -Recurse -File -Filter '*_test.dart' |
        Sort-Object FullName | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
}
if (!$Tests.Count) { throw 'No tests found.' }
Push-Location -LiteralPath $project
try {
    flutter pub get --offline
    if ($LASTEXITCODE -ne 0) { throw 'Run flutter pub get in the project first.' }
    flutter test --no-pub --reporter expanded --concurrency $Concurrency @Tests
    if ($LASTEXITCODE -ne 0) { throw 'Mobile test suite failed.' }
} finally {
    Pop-Location
}
