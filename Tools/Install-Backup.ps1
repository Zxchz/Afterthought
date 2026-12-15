# Windows, current user only. Run once from a permanent location, outside Drive.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $Destination
)
$ErrorActionPreference = 'Stop'
$Node = (Get-Command node.exe -CommandType Application).Source
$Helper = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'backup.mjs')).Path
$SourcePath = (Resolve-Path -LiteralPath $Source).Path
$DestinationPath = [System.IO.Path]::GetFullPath($Destination)
if ($SourcePath.Contains('"') -or $DestinationPath.Contains('"')) { throw 'Invalid path.' }
if ($Helper.StartsWith($SourcePath, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Keep the program outside your synced backup folder.'
}
& $Node $Helper copy $SourcePath $DestinationPath
if ($LASTEXITCODE -ne 0) { throw 'No complete backup was copied or checked. Check Drive, paths and NTFS storage first.' }
$Name = 'Afterthought encrypted copies'
$Owner = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$Arguments = '"{0}" watch "{1}" "{2}"' -f $Helper, $SourcePath.TrimEnd('\'), $DestinationPath.TrimEnd('\')
$Action = New-ScheduledTaskAction -Execute $Node -Argument $Arguments
$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $Owner
$Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 5)
$Principal = New-ScheduledTaskPrincipal -UserId $Owner -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $Name -Action $Action -Trigger $Trigger -Settings $Settings -Principal $Principal | Out-Null
Start-ScheduledTask -TaskName $Name
Write-Output 'Backup task started. Check Afterthought-status.json in the independent folder.'
