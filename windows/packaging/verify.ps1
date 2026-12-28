# Run only on an isolated Windows runner. Inno Setup registers a per-user install.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Package verification requires a disposable GitHub-hosted runner.'
}
$root = Join-Path $env:RUNNER_TEMP ("novelai-" + [guid]::NewGuid())
$installed = Join-Path $root 'Installed App'
$portable = Join-Path $root 'Portable App'
$release = 'build/windows/x64/runner/Release'
$setup = 'dist-artifacts/NovelAI-Desktop-Windows-Setup.exe'
$zip = 'dist-artifacts/NovelAI-Desktop-Windows-Portable.zip'
$runtime = @('MSVCP140.dll', 'VCRUNTIME140.dll', 'VCRUNTIME140_1.dll')

function Test-NovelAIPackage([string]$directory) {
    if (Test-Path -LiteralPath (Join-Path $directory 'storage_key_test.exe')) {
        throw "Test executable in $directory"
    }
    foreach ($name in $runtime + @('novel_ai_desktop.exe', 'flutter_windows.dll', 'data/app.so')) {
        $source = Get-FileHash -LiteralPath (Join-Path $release $name)
        $packaged = Get-FileHash -LiteralPath (Join-Path $directory $name)
        if ($packaged.Hash -ne $source.Hash) { throw "Mismatched $name in $directory" }
    }
    $app = Join-Path $directory 'novel_ai_desktop.exe'
    $first = Start-Process -FilePath $app -PassThru
    try {
        $deadline = [datetime]::UtcNow.AddSeconds(45)
        while (-not $first.HasExited -and $first.MainWindowHandle -eq 0 -and
               [datetime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 250
            $first.Refresh()
        }
        if ($first.HasExited -or $first.MainWindowHandle -eq 0) {
            throw "Application did not display its first frame: $directory"
        }
        # A developer image has a global CRT. Require the app-local copy to load.
        foreach ($name in $runtime) {
            $module = $first.Modules | Where-Object ModuleName -EQ $name
            if (!$module -or $module.FileName -ne (Join-Path $directory $name)) {
                throw "Did not load $name from $directory"
            }
        }
        $second = Start-Process -FilePath $app -PassThru
        try {
            if (!$second.WaitForExit(15000) -or $second.ExitCode -ne 0 -or $first.HasExited) {
                throw 'A second launch did not activate the original process.'
            }
        } finally {
            if (!$second.HasExited) { $second.Kill(); $second.WaitForExit() }
        }
    } finally {
        if (!$first.HasExited) { $first.Kill(); $first.WaitForExit() }
    }
}

try {
    Expand-Archive -LiteralPath $zip -DestinationPath $portable
    Test-NovelAIPackage $portable
    $argsList = '/CURRENTUSER /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="' + $installed + '"'
    $install = Start-Process -FilePath $setup -ArgumentList $argsList -Wait -PassThru
    if ($install.ExitCode -ne 0) { throw "Installer failed: $($install.ExitCode)" }
    Test-NovelAIPackage $installed
} finally {
    $uninstaller = Join-Path $installed 'unins000.exe'
    if (Test-Path -LiteralPath $uninstaller) {
        Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT /NORESTART' -Wait
    }
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
