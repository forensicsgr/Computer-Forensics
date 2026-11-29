# Run from the folder you want to copy into C:\Tools.
$ErrorActionPreference = 'Stop'

function Test-PathEntry {
    param([string]$PathList, [string]$Directory)

    foreach ($entry in ($PathList -split ';')) {
        $expanded = [Environment]::ExpandEnvironmentVariables($entry.Trim().Trim([char]'"'))
        if ($expanded.Replace('/', '\').TrimEnd([char]'\') -ieq $Directory) {
            return $true
        }
    }
    return $false
}

$location = Get-Location
if ($location.Provider.Name -ne 'FileSystem') {
    throw 'Run this script from a filesystem folder.'
}
$source = Get-Item -LiteralPath $location.ProviderPath
if (-not $source.Parent -or $source.Name.Contains(';')) {
    throw 'Choose a folder below a drive root with a name that contains no semicolons.'
}

$toolsRoot = 'C:\Tools'
$destination = Join-Path $toolsRoot $source.Name
$bin = Join-Path $destination 'bin'
if ($source.FullName -ieq $destination -or
    $destination.StartsWith($source.FullName + '\', [StringComparison]::OrdinalIgnoreCase) -or
    $source.FullName.StartsWith($destination + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw "Source and destination overlap. Source: $($source.FullName). Destination: $destination."
}

# Copy the directory tree, including hidden files and empty subdirectories.
# Preserve source links as links. Leave destination-only files in place.
$PSNativeCommandUseErrorActionPreference = $false
& "$env:SystemRoot\System32\robocopy.exe" $source.FullName $destination /E /SL /SJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
$copyStatus = $LASTEXITCODE
if ($copyStatus -ge 8) {
    throw "Robocopy failed with exit code $copyStatus. Check the copy output and permissions on $toolsRoot."
}
if (-not (Test-Path -LiteralPath $bin -PathType Container)) {
    [IO.Directory]::CreateDirectory($bin) | Out-Null
}
Write-Host "Copied to $destination"

# Preserve the raw user PATH and its registry type, including any %VAR% entries.
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
try {
    $userPath = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if (-not (Test-PathEntry $userPath $bin)) {
        $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
        if ($key.GetValueNames() -contains 'Path') {
            $kind = $key.GetValueKind('Path')
        }
        $newPath = if ($userPath -and -not $userPath.EndsWith(';')) {
            "$userPath;$bin"
        } else {
            "$userPath$bin"
        }
        $key.SetValue('Path', $newPath, $kind)
        $pathChanged = $true
        Write-Host "Added to Windows user PATH: $bin"
    } else {
        $pathChanged = $false
        Write-Host "Already on Windows user PATH: $bin"
    }
} finally {
    $key.Dispose()
}

if (-not (Test-PathEntry $env:Path $bin)) {
    $env:Path = if ($env:Path) { "$($env:Path.TrimEnd(';'));$bin" } else { $bin }
}

if ($pathChanged) {
    try {
        if (-not ('ToolsFolderInstaller.EnvironmentNotification' -as [type])) {
            Add-Type -Name EnvironmentNotification -Namespace ToolsFolderInstaller -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(
    System.IntPtr window, uint message, System.UIntPtr wParam, string lParam,
    uint flags, uint timeout, out System.UIntPtr result);
'@
        }
        $result = [UIntPtr]::Zero
        $sent = [ToolsFolderInstaller.EnvironmentNotification]::SendMessageTimeout(
            [IntPtr]0xFFFF, 0x001A, [UIntPtr]::Zero, 'Environment', 2, 1000, [ref]$result)
        if ($sent -eq [IntPtr]::Zero) {
            Write-Warning 'The PATH was saved. Sign out and back in if new terminals still use the old PATH.'
        }
    } catch {
        Write-Warning 'The PATH was saved. Sign out and back in if new terminals still use the old PATH.'
    }
}
