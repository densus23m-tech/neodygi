$ErrorActionPreference = "Stop"
$docs = [Environment]::GetFolderPath("MyDocuments")
$hostDir = Join-Path $docs "VMwareBot\Host"
$hostExe = Join-Path $hostDir "HostSheetBridge.exe"
$wdDir   = Join-Path $docs "VMwareBot\Watchdog"
$wdExe   = Join-Path $wdDir "VMwareWatchdog.exe"

$curUser   = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $curUser -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew
$tLogon    = New-ScheduledTaskTrigger -AtLogOn -User $curUser
$tRepeat   = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)

$oldGuard = Join-Path $hostDir "host_guard.ps1"
if (Test-Path $oldGuard) { Remove-Item $oldGuard -Force -ErrorAction SilentlyContinue }

$hAction  = New-ScheduledTaskAction -Execute $hostExe -Argument "--noupdate" -WorkingDirectory $hostDir
$wdAction = New-ScheduledTaskAction -Execute $wdExe -WorkingDirectory $wdDir

Register-ScheduledTask -TaskName "PB_HostSheetBridge_Guard" -Action $hAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null
Register-ScheduledTask -TaskName "VMwareWatchdog" -Action $wdAction -Trigger @($tLogon, $tRepeat) -Principal $principal -Settings $settings -Force | Out-Null

$t1 = Get-ScheduledTask -TaskName "PB_HostSheetBridge_Guard"
$t2 = Get-ScheduledTask -TaskName "VMwareWatchdog"
Write-Output "[OK] PB_HostSheetBridge_Guard -> $($t1.Actions[0].Execute) $($t1.Actions[0].Arguments) (RunLevel=$($t1.Principal.RunLevel), 0% PowerShell!)"
Write-Output "[OK] VMwareWatchdog           -> $($t2.Actions[0].Execute) (RunLevel=$($t2.Principal.RunLevel), 0% PowerShell!)"
