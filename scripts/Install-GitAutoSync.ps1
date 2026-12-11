[CmdletBinding()]
param(
    [string] $Repository = (Split-Path $PSScriptRoot -Parent),
    [switch] $StartNow
)
$ErrorActionPreference = 'Stop'
$repositoryRoot = (Resolve-Path -LiteralPath $Repository).Path
$syncScript = Join-Path $repositoryRoot 'scripts/git_autosync.py'
$configuration = Join-Path $repositoryRoot '.git/echelbee-autosync.json'
if (!(Test-Path -LiteralPath $configuration)) {
    throw 'Create the local .git/echelbee-autosync.json configuration first.'
}
$pythonExecutable = (& python -c 'import sys; print(sys.executable)').Trim()
$pythonWindowless = Join-Path (Split-Path $pythonExecutable -Parent) 'pythonw.exe'
if (!(Test-Path -LiteralPath $pythonWindowless)) { throw 'pythonw.exe is required for quiet background backups.' }
$startupFolder = [Environment]::GetFolderPath('Startup')
$shortcutPath = Join-Path $startupFolder 'Echelbee FSM Git Auto Sync.lnk'
$shellObject = New-Object -ComObject WScript.Shell
$shortcut = $shellObject.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $pythonWindowless
$shortcut.Arguments = '"' + $syncScript + '" --watch --repo "' + $repositoryRoot + '"'
$shortcut.WorkingDirectory = $repositoryRoot
$shortcut.WindowStyle = 7
$shortcut.Description = 'Back up saved Ech El Bee project changes to its GitHub repository.'
$shortcut.Save()
if ($StartNow) {
    Start-Process -FilePath $pythonWindowless -ArgumentList $shortcut.Arguments -WorkingDirectory $repositoryRoot -WindowStyle Hidden
}
Write-Output 'Automatic Git backup startup entry installed for the current Windows user.'
Write-Output $shortcutPath
