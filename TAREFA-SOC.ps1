$Action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\PS\SOC.ps1" -IncludeFirewall'

$Trigger = New-ScheduledTaskTrigger `
    -Once `
    -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes 5)

$Settings = New-ScheduledTaskSettingsSet `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit ([TimeSpan]::Zero)

Register-ScheduledTask `
    -TaskName "SOC Monitor V6.1" `
    -Action $Action `
    -Trigger $Trigger `
    -Settings $Settings `
    -Description "Monitorizacao SOC Windows a cada 5 minutos" `
    -RunLevel Highest `
    -Force