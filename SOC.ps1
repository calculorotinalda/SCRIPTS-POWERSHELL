#requires -Version 5.1
<#
SOC MONITOR V6.1 PREMIUM INTERACTIVE
Relatorios:
- index.html
- alerts.html
- network.html
- processes.html
- persistence.html
- sysmon.html
- firewall.html

Executar como Administrador.
#>
[CmdletBinding()]
param(
    [int]$IntervalSeconds = 30,
    [switch]$Once,
    [switch]$IncludeFirewall,
    [switch]$OpenDashboard,
    [int]$MaxAlerts = 2000,
    [string]$OutputPath = "$env:ProgramData\SOCMonitorV61"
)

$ErrorActionPreference = "Continue"

# ============================================================
# 1. CONFIGURACAO
# ============================================================
New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null

$script:Files = @{
    Dashboard   = Join-Path $OutputPath "index.html"
    Alerts      = Join-Path $OutputPath "alerts.html"
    Network     = Join-Path $OutputPath "network.html"
    Processes   = Join-Path $OutputPath "processes.html"
    Persistence = Join-Path $OutputPath "persistence.html"
    Sysmon      = Join-Path $OutputPath "sysmon.html"
    Firewall    = Join-Path $OutputPath "firewall.html"
}

$script:StateFile           = Join-Path $OutputPath "soc-state.json"
$script:BaselineFile        = Join-Path $OutputPath "persistence-baseline.json"
$script:Alerts              = New-Object System.Collections.ArrayList
$script:SeenSysmon          = @{}
$script:PreviousConnections = @{}
$script:SignatureCache      = @{}
$script:LastScan            = (Get-Date).AddMinutes(-5)

# ============================================================
# 2. CARREGAR E GUARDAR ESTADO PERSISTENTE
# ============================================================
function Import-SOCState {
    if (!(Test-Path $script:StateFile)) { return }
    try {
        $state = Get-Content $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($state.Alerts) {
            foreach ($alert in $state.Alerts) {
                [void]$script:Alerts.Add($alert)
            }
        }
        if ($state.SeenSysmon) {
            foreach ($id in $state.SeenSysmon) {
                $script:SeenSysmon[[string]$id] = $true
            }
        }
        if ($state.PreviousConnections) {
            foreach ($key in $state.PreviousConnections) {
                $script:PreviousConnections[[string]$key] = $true
            }
        }
        if ($state.LastScan) {
            try { $script:LastScan = [datetime]$state.LastScan } catch {}
        }
        Write-Host "Estado anterior carregado ($($script:Alerts.Count) alertas)." -ForegroundColor Green
    }
    catch {
        Write-Warning "Nao foi possivel carregar o estado anterior: $_"
    }
}

function Save-SOCState {
    # Ordena os RecordIds numericamente para descartar apenas os mais antigos
    $sortedSysmon = @($script:SeenSysmon.Keys | Sort-Object { [int64]$_ } | Select-Object -Last 10000)
    $state = [PSCustomObject]@{
        LastScan            = (Get-Date).ToString("o")
        Alerts              = @($script:Alerts | Select-Object -Last $MaxAlerts)
        SeenSysmon          = $sortedSysmon
        PreviousConnections = @($script:PreviousConnections.Keys | Select-Object -Last 10000)
    }
    $state | ConvertTo-Json -Depth 8 | Set-Content -Path $script:StateFile -Encoding UTF8
}

Import-SOCState

# ============================================================
# 3. CSS PREMIUM
# ============================================================
$script:CSS = @'
:root {
    --bg:#080d18; --panel:#111a2b; --panel2:#17243a; --border:#263750;
    --text:#eaf1fa; --muted:#91a2ba; --blue:#54b9ff; --purple:#9282ff;
    --green:#29d6a1; --yellow:#ffbd59; --red:#ff637d;
}
* { box-sizing:border-box; }
body {
    margin:0;
    background: radial-gradient(circle at 15% 0%,#1b3153 0,transparent 35%), var(--bg);
    color:var(--text);
    font-family:Segoe UI,Arial,sans-serif;
    font-size:14px;
}
.container { max-width:1650px; margin:auto; padding:25px; }
.header {
    display:flex; justify-content:space-between; align-items:center; gap:20px;
    padding:25px; margin-bottom:22px;
    background:linear-gradient(120deg,#1b3150,#111a2b);
    border:1px solid var(--border); border-radius:17px; box-shadow:0 12px 35px #0005;
}
.brand { font-size:26px; font-weight:800; letter-spacing:1px; }
.brand span { color:var(--blue); }
.subtitle { color:var(--muted); margin-top:7px; }
.status {
    background:#14372f; color:var(--green); border:1px solid #23664f;
    padding:10px 15px; border-radius:30px; font-weight:700;
}
.nav { display:flex; flex-wrap:wrap; gap:9px; margin:20px 0 25px; }
.nav a {
    text-decoration:none; color:var(--muted); background:var(--panel);
    border:1px solid var(--border); padding:11px 15px; border-radius:9px; transition:.2s;
}
.nav a:hover, .nav a.active { color:white; border-color:var(--blue); background:#203653; }
.grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(180px,1fr)); gap:15px; margin-bottom:22px; }
.card {
    background:linear-gradient(145deg,var(--panel2),var(--panel));
    border:1px solid var(--border); border-radius:14px; padding:21px; box-shadow:0 10px 25px #0003;
}
.card-label { color:var(--muted); font-size:11px; text-transform:uppercase; letter-spacing:1px; }
.card-value { font-size:34px; font-weight:800; margin-top:12px; }
.blue { color:var(--blue); }
.green { color:var(--green); }
.yellow { color:var(--yellow); }
.red { color:var(--red); }
.purple { color:var(--purple); }
.section {
    background:var(--panel); border:1px solid var(--border);
    border-radius:15px; padding:22px; margin-bottom:22px; box-shadow:0 10px 30px #0003;
}
.section h2 { margin:0 0 10px; font-size:18px; }
.section-description { color:var(--muted); margin-bottom:18px; }
.chart-grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(280px,1fr)); gap:18px; }
.chart-box { background:#0c1423; border:1px solid var(--border); padding:20px; border-radius:12px; min-height:180px; }
.chart-title { font-weight:700; margin-bottom:15px; }
.donut { width:145px; height:145px; border-radius:50%; margin:10px auto; position:relative; }
.donut:after { content:""; position:absolute; inset:24px; background:#0c1423; border-radius:50%; }
.donut-center {
    position:absolute; inset:0; display:flex; align-items:center; justify-content:center;
    z-index:2; font-size:24px; font-weight:800;
}
.legend { display:flex; flex-wrap:wrap; justify-content:center; gap:13px; color:var(--muted); font-size:12px; margin-top:12px; }
.legend span:before {
    content:""; display:inline-block; width:9px; height:9px;
    border-radius:3px; margin-right:6px; background:var(--legend);
}
.bar-row { display:grid; grid-template-columns:110px 1fr 40px; gap:10px; align-items:center; margin:12px 0; color:var(--muted); font-size:12px; }
.bar { height:10px; background:#263650; border-radius:10px; overflow:hidden; }
.bar-fill { height:100%; background:linear-gradient(90deg,var(--blue),var(--purple)); border-radius:10px; }
.toolbar { display:flex; flex-wrap:wrap; gap:10px; margin-bottom:15px; }
.toolbar input,.toolbar select {
    background:#0c1423; color:var(--text); border:1px solid var(--border);
    padding:11px 13px; border-radius:8px; outline:none;
}
.toolbar input { min-width:240px; flex:1; }
.toolbar input:focus,.toolbar select:focus { border-color:var(--blue); }
.table-wrap { overflow-x:auto; }
table { width:100%; border-collapse:collapse; min-width:700px; }
th {
    background:#1b2b43; color:#b9d9fb; text-transform:uppercase;
    letter-spacing:.6px; font-size:11px; text-align:left; padding:13px; cursor:pointer; user-select:none;
}
td { padding:12px 13px; border-bottom:1px solid #26354c; color:#dce7f5; max-width:420px; word-break:break-word; }
tr:hover td { background:#54b9ff0b; }
.badge { display:inline-block; padding:5px 9px; border-radius:20px; font-size:11px; font-weight:800; }
.badge-high { background:#ff637d20; color:#ff899b; }
.badge-medium { background:#ffbd5920; color:#ffd18a; }
.badge-low { background:#29d6a120; color:#65e8c0; }
.empty { color:var(--muted); text-align:center; padding:25px; }
.footer { text-align:center; color:var(--muted); padding:25px; font-size:12px; }
@media(max-width:700px) {
    .container { padding:12px; }
    .header { flex-direction:column; align-items:flex-start; }
    .brand { font-size:21px; }
}
'@

# ============================================================
# 4. HTML E TABELAS INTERATIVAS
# ============================================================
function ConvertTo-SafeHTML {
    param([object]$Value)
    if ($null -eq $Value) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function New-HTMLTable {
    param(
        [object[]]$Data,
        [string[]]$Columns,
        [string]$TableId = "dataTable"
    )

    if (!$Data -or $Data.Count -eq 0) {
        return '<div class="empty">Sem registos disponiveis.</div>'
    }

    $hasSeverity = ($Columns -contains "Severity") -or ($Columns -contains "Risk")

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<div class="toolbar">')
    [void]$sb.AppendLine("  <input type=`"text`" class=`"table-search`" data-table=`"$TableId`" placeholder=`"Pesquisar nesta tabela...`">")
    if ($hasSeverity) {
        [void]$sb.AppendLine("  <select class=`"severity-filter`" data-table=`"$TableId`">")
        [void]$sb.AppendLine('    <option value="ALL">Todas as severidades</option>')
        [void]$sb.AppendLine('    <option value="HIGH">HIGH</option>')
        [void]$sb.AppendLine('    <option value="MEDIUM">MEDIUM</option>')
        [void]$sb.AppendLine('    <option value="LOW">LOW</option>')
        [void]$sb.AppendLine('  </select>')
    }
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('<div class="table-wrap">')
    [void]$sb.AppendLine("<table id=`"$TableId`">")
    [void]$sb.AppendLine('  <thead><tr>')
    foreach ($column in $Columns) {
        [void]$sb.AppendLine("    <th>$(ConvertTo-SafeHTML $column)</th>")
    }
    [void]$sb.AppendLine('  </tr></thead>')
    [void]$sb.AppendLine('  <tbody>')

    foreach ($row in $Data) {
        $severity = ""
        if ($row.PSObject.Properties.Name -contains "Severity") {
            $severity = [string]$row.Severity
        }
        elseif ($row.PSObject.Properties.Name -contains "Risk") {
            $severity = [string]$row.Risk
        }

        [void]$sb.AppendLine("    <tr data-severity=`"$(ConvertTo-SafeHTML $severity)`">")
        foreach ($column in $Columns) {
            $value = $row.$column
            if ($column -eq "Severity" -or $column -eq "Risk") {
                $badgeClass = switch ([string]$value) {
                    "HIGH"   { "badge-high" }
                    "MEDIUM" { "badge-medium" }
                    default  { "badge-low" }
                }
                [void]$sb.AppendLine("      <td><span class=`"badge $badgeClass`">$(ConvertTo-SafeHTML $value)</span></td>")
            }
            else {
                [void]$sb.AppendLine("      <td>$(ConvertTo-SafeHTML $value)</td>")
            }
        }
        [void]$sb.AppendLine('    </tr>')
    }

    [void]$sb.AppendLine('  </tbody>')
    [void]$sb.AppendLine('</table>')
    [void]$sb.AppendLine('</div>')
    return $sb.ToString()
}

$script:JavaScript = @'
document.querySelectorAll(".table-search").forEach(function(input) {
    input.addEventListener("input", function() {
        const table = document.getElementById(this.dataset.table);
        const query = this.value.toLowerCase();
        table.querySelectorAll("tbody tr").forEach(function(row) {
            row.style.display = row.innerText.toLowerCase().includes(query) ? "" : "none";
        });
    });
});
document.querySelectorAll(".severity-filter").forEach(function(select) {
    select.addEventListener("change", function() {
        const table = document.getElementById(this.dataset.table);
        const severity = this.value;
        table.querySelectorAll("tbody tr").forEach(function(row) {
            const rowSeverity = row.dataset.severity || "";
            row.style.display = severity === "ALL" || rowSeverity === severity ? "" : "none";
        });
    });
});
document.querySelectorAll("th").forEach(function(header, index) {
    header.addEventListener("click", function() {
        const table = header.closest("table");
        const tbody = table.querySelector("tbody");
        const rows = Array.from(tbody.querySelectorAll("tr"));
        const ascending = header.dataset.order !== "asc";
        rows.sort(function(a, b) {
            const x = a.children[index].innerText.toLowerCase();
            const y = b.children[index].innerText.toLowerCase();
            return ascending ? x.localeCompare(y, undefined, { numeric: true }) : y.localeCompare(x, undefined, { numeric: true });
        });
        rows.forEach(function(row) { tbody.appendChild(row); });
        header.dataset.order = ascending ? "asc" : "desc";
    });
});
'@

function New-HTMLPage {
    param(
        [string]$Title,
        [string]$ActiveFile,
        [string]$Content
    )

    $pages = @(
        @{ File = "index.html";       Label = "Dashboard" }
        @{ File = "alerts.html";      Label = "Alertas" }
        @{ File = "network.html";     Label = "Rede" }
        @{ File = "processes.html";   Label = "Processos" }
        @{ File = "persistence.html"; Label = "Persistencia" }
        @{ File = "sysmon.html";      Label = "Sysmon" }
        @{ File = "firewall.html";    Label = "Firewall" }
    )

    $navLinks = ($pages | ForEach-Object {
        $cls = if ($_.File -eq $ActiveFile) { ' class="active"' } else { '' }
        "<a href=`"$($_.File)`"$cls>$($_.Label)</a>"
    }) -join "`n"

    $refreshTag = if (!$Once) { "<meta http-equiv=`"refresh`" content=`"$IntervalSeconds`">" } else { "" }

    return @"
<!DOCTYPE html>
<html lang="pt">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
$refreshTag
<title>SOC Monitor V6.1 - $(ConvertTo-SafeHTML $Title)</title>
<style>
$script:CSS
</style>
</head>
<body>
<div class="container">
    <div class="header">
        <div>
            <div class="brand">SOC MONITOR <span>V6.1</span></div>
            <div class="subtitle">Security Operations Center | Interactive Edition | Host: $env:COMPUTERNAME</div>
        </div>
        <div class="status">&#9679; MONITORIZACAO ATIVA</div>
    </div>
    <nav class="nav">
        $navLinks
    </nav>
    $Content
    <div class="footer">
        SOC Monitor V6.1 Premium | Atualizacao: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss") | Relatorio gerado localmente no Windows
    </div>
</div>
<script>
$script:JavaScript
</script>
</body>
</html>
"@
}

function Save-HTML {
    param(
        [string]$Path,
        [string]$Title,
        [string]$Content
    )
    $fileName = Split-Path $Path -Leaf
    New-HTMLPage -Title $Title -ActiveFile $fileName -Content $Content | Set-Content -Path $Path -Encoding UTF8
}

# ============================================================
# 5. ALERTAS PERSISTENTES
# ============================================================
function Add-SOCAlert {
    param(
        [string]$Severity,
        [string]$Category,
        [string]$Message,
        [string]$Details = ""
    )
    $alert = [PSCustomObject]@{
        Time     = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        Severity = $Severity
        Category = $Category
        Message  = $Message
        Details  = $Details
    }
    [void]$script:Alerts.Add($alert)
    while ($script:Alerts.Count -gt $MaxAlerts) {
        $script:Alerts.RemoveAt(0)
    }
    $color = switch ($Severity) {
        "HIGH"   { "Red" }
        "MEDIUM" { "Yellow" }
        default  { "Gray" }
    }
    Write-Host "[$Severity] $Category - $Message" -ForegroundColor $color
}

# ============================================================
# 6. PROCESSOS
# ============================================================
function Get-ProcessInventory {
    $results = @()
    $map = @{}
    try {
        $all = @(Get-CimInstance Win32_Process -ErrorAction Stop)
        foreach ($p in $all) {
            $map[[int]$p.ProcessId] = $p
        }
        foreach ($p in $all) {
            $parentName = "Unknown"
            if ($map.ContainsKey([int]$p.ParentProcessId)) {
                $parentName = $map[[int]$p.ParentProcessId].Name
            }
            $path = [string]$p.ExecutablePath
            $signature = "Unknown"
            if ($path) {
                if ($script:SignatureCache.ContainsKey($path)) {
                    $signature = $script:SignatureCache[$path]
                }
                elseif (Test-Path -LiteralPath $path -PathType Leaf) {
                    try {
                        $signature = [string](Get-AuthenticodeSignature -FilePath $path).Status
                        $script:SignatureCache[$path] = $signature
                    }
                    catch {}
                }
            }
            $results += [PSCustomObject]@{
                Time        = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                ProcessId   = $p.ProcessId
                ParentPID   = $p.ParentProcessId
                ProcessName = $p.Name
                ParentName  = $parentName
                Executable  = $path
                Signature   = $signature
                CommandLine = $p.CommandLine
            }
        }
    }
    catch {
        Write-Warning "Erro no inventario de processos: $_"
    }
    return $results
}

# ============================================================
# 7. REDE
# ============================================================
function Test-PublicIP {
    param([string]$Address)
    $ip = $null
    if (![System.Net.IPAddress]::TryParse($Address, [ref]$ip)) { return $false }
    if ($ip.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $ip.GetAddressBytes()
    if ($b[0] -eq 10 -or $b[0] -eq 127 -or $b[0] -eq 0) { return $false }
    if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $false }
    if ($b[0] -eq 192 -and $b[1] -eq 168) { return $false }
    if ($b[0] -eq 169 -and $b[1] -eq 254) { return $false }
    if ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) { return $false }
    if ($b[0] -ge 224) { return $false }
    return $true
}

function Test-UserWritablePath {
    param([string]$Path)
    if (!$Path) { return $false }
    $p = $Path.ToLowerInvariant()
    return (
        $p.Contains("\users\") -or
        $p.Contains("\appdata\") -or
        $p.Contains("\temp\") -or
        $p.Contains("\downloads\") -or
        $p.Contains("\public\")
    )
}

function Get-NetworkInventory {
    param([object[]]$Processes)
    $results = @()
    $map = @{}
    foreach ($p in $Processes) {
        $map[[int]$p.ProcessId] = $p
    }
    try {
        $connections = Get-NetTCPConnection -State Established -ErrorAction Stop
        foreach ($c in $connections) {
            $ownerPid  = [int]$c.OwningProcess
            $name      = "Unknown"
            $path      = ""
            $signature = "Unknown"
            if ($map.ContainsKey($ownerPid)) {
                $name      = $map[$ownerPid].ProcessName
                $path      = $map[$ownerPid].Executable
                $signature = $map[$ownerPid].Signature
            }

            $risk   = "LOW"
            $reason = "Ligacao TCP estabelecida"
            $isPublic   = Test-PublicIP $c.RemoteAddress
            $isWritable = Test-UserWritablePath $path

            if ($isPublic -and $isWritable) {
                $risk   = "MEDIUM"
                $reason = "Processo em pasta gravavel ligado a IP publico"
            }
            if ($isPublic -and $signature -eq "NotSigned" -and $isWritable) {
                $risk   = "HIGH"
                $reason = "Executavel nao assinado em pasta gravavel com ligacao externa"
            }

            $entry = [PSCustomObject]@{
                Time          = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                ProcessId     = $ownerPid
                ProcessName   = $name
                Executable    = $path
                Signature     = $signature
                LocalAddress  = $c.LocalAddress
                LocalPort     = $c.LocalPort
                RemoteAddress = $c.RemoteAddress
                RemotePort    = $c.RemotePort
                Risk          = $risk
                Reason        = $reason
            }
            $results += $entry

            $key = "$ownerPid|$($c.RemoteAddress)|$($c.RemotePort)"
            if (!$script:PreviousConnections.ContainsKey($key)) {
                if ($risk -ne "LOW") {
                    Add-SOCAlert -Severity $risk `
                        -Category "Network" `
                        -Message "Nova ligacao potencialmente suspeita" `
                        -Details "$name | $($c.RemoteAddress):$($c.RemotePort) | $path"
                }
                $script:PreviousConnections[$key] = $true
            }
        }
    }
    catch {
        Write-Warning "Erro ao recolher ligacoes TCP: $_"
    }
    return $results
}

# ============================================================
# 8. PERSISTENCIA
# ============================================================
function Get-PersistenceInventory {
    $items = @()
    $registryPaths = @(
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce"
    )
    foreach ($path in $registryPaths) {
        if (Test-Path $path) {
            try {
                $props = Get-ItemProperty $path
                foreach ($prop in $props.PSObject.Properties) {
                    if ($prop.Name -notlike "PS*") {
                        $items += [PSCustomObject]@{
                            Type   = "Registry Run"
                            Source = $path
                            Name   = $prop.Name
                            Value  = [string]$prop.Value
                        }
                    }
                }
            }
            catch {}
        }
    }

    foreach ($folder in @(
        [Environment]::GetFolderPath("Startup"),
        [Environment]::GetFolderPath("CommonStartup")
    )) {
        if ($folder -and (Test-Path $folder)) {
            Get-ChildItem $folder -Force -ErrorAction SilentlyContinue | ForEach-Object {
                $items += [PSCustomObject]@{
                    Type   = "Startup Folder"
                    Source = $folder
                    Name   = $_.Name
                    Value  = $_.FullName
                }
            }
        }
    }

    try {
        Get-CimInstance Win32_Service | ForEach-Object {
            $items += [PSCustomObject]@{
                Type   = "Service"
                Source = $_.StartMode
                Name   = $_.Name
                Value  = $_.PathName
            }
        }
    }
    catch {}

    try {
        Get-ScheduledTask | ForEach-Object {
            $task = $_
            $actions = ($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join " | "
            $items += [PSCustomObject]@{
                Type   = "Scheduled Task"
                Source = $task.TaskPath
                Name   = $task.TaskName
                Value  = $actions
            }
        }
    }
    catch {}

    foreach ($className in @(
        "__EventFilter",
        "CommandLineEventConsumer",
        "ActiveScriptEventConsumer",
        "__FilterToConsumerBinding"
    )) {
        try {
            Get-CimInstance -Namespace root\subscription -ClassName $className -ErrorAction Stop | ForEach-Object {
                $items += [PSCustomObject]@{
                    Type   = "WMI"
                    Source = $className
                    Name   = [string]$_.Name
                    Value  = [string]$_.CommandLineTemplate
                }
            }
        }
        catch {}
    }
    return $items
}

function Compare-PersistenceBaseline {
    param([object[]]$Current)
    $currentKeys = @(
        $Current | ForEach-Object { "$($_.Type)|$($_.Source)|$($_.Name)|$($_.Value)" }
    )
    if (!(Test-Path $script:BaselineFile)) {
        $currentKeys | ConvertTo-Json | Set-Content $script:BaselineFile -Encoding UTF8
        Write-Host "Baseline inicial de persistencia criado." -ForegroundColor Cyan
        return
    }
    try {
        $oldKeys = @(Get-Content $script:BaselineFile -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
    catch {
        $oldKeys = @()
    }
    $oldMap = @{}
    foreach ($key in $oldKeys) {
        $oldMap[[string]$key] = $true
    }
    foreach ($item in $Current) {
        $key = "$($item.Type)|$($item.Source)|$($item.Name)|$($item.Value)"
        if (!$oldMap.ContainsKey($key)) {
            Add-SOCAlert -Severity "HIGH" `
                -Category "Persistence" `
                -Message "Nova entrada de persistencia detetada" `
                -Details "$($item.Type) | $($item.Name) | $($item.Value)"
        }
    }
    $currentKeys | ConvertTo-Json | Set-Content $script:BaselineFile -Encoding UTF8
}

# ============================================================
# 9. SYSMON
# ============================================================
function Get-SysmonInventory {
    $results = @()
    $logName = "Microsoft-Windows-Sysmon/Operational"
    if (!(Get-WinEvent -ListLog $logName -ErrorAction SilentlyContinue)) { return $results }
    try {
        $events = Get-WinEvent -FilterHashtable @{
            LogName   = $logName
            Id        = @(1, 3, 7, 8, 11, 12, 13, 14, 22)
            StartTime = $script:LastScan.AddMinutes(-2)
        } -ErrorAction Stop

        foreach ($event in $events) {
            $key = [string]$event.RecordId
            if ($script:SeenSysmon.ContainsKey($key)) { continue }
            $script:SeenSysmon[$key] = $true
            try {
                [xml]$xml = $event.ToXml()
                $data = @{}
                foreach ($node in $xml.Event.EventData.Data) {
                    $data[[string]$node.Name] = [string]$node.'#text'
                }
                $record = [PSCustomObject]@{
                    Time            = $event.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
                    EventId         = $event.Id
                    RecordId        = $event.RecordId
                    ProcessId       = $data["ProcessId"]
                    Image           = $data["Image"]
                    CommandLine     = $data["CommandLine"]
                    ParentImage     = $data["ParentImage"]
                    DestinationIp   = $data["DestinationIp"]
                    DestinationPort = $data["DestinationPort"]
                    QueryName       = $data["QueryName"]
                    TargetFilename  = $data["TargetFilename"]
                    Details         = ($data | ConvertTo-Json -Compress)
                }
                $results += $record

                if ($event.Id -eq 8) {
                    Add-SOCAlert -Severity "MEDIUM" `
                        -Category "Sysmon" `
                        -Message "Evento CreateRemoteThread registado" `
                        -Details $record.Details
                }
                if ($event.Id -eq 1 -and (Test-UserWritablePath $data["Image"])) {
                    Add-SOCAlert -Severity "MEDIUM" `
                        -Category "Sysmon" `
                        -Message "Processo iniciado em pasta gravavel" `
                        -Details $record.Details
                }
            }
            catch {}
        }
    }
    catch {}
    return $results
}

# ============================================================
# 10. FIREWALL
# ============================================================
function Get-FirewallInventory {
    if (!$IncludeFirewall) { return @() }
    $results = @()
    try {
        Get-NetFirewallRule -Enabled True -ErrorAction Stop | ForEach-Object {
            $results += [PSCustomObject]@{
                Name        = $_.Name
                DisplayName = $_.DisplayName
                Direction   = $_.Direction
                Action      = $_.Action
                Profile     = $_.Profile
            }
        }
    }
    catch {
        Write-Warning "Erro ao recolher regras Firewall: $_"
    }
    return $results
}

# ============================================================
# 11. GRAFICOS DO DASHBOARD
# ============================================================
function New-DashboardCharts {
    $high   = @($script:Alerts | Where-Object Severity -eq "HIGH").Count
    $medium = @($script:Alerts | Where-Object Severity -eq "MEDIUM").Count
    $low    = @($script:Alerts | Where-Object Severity -eq "LOW").Count
    $total  = $high + $medium + $low

    if ($total -gt 0) {
        $highDeg   = [math]::Round(($high / $total) * 360, 1)
        $mediumDeg = [math]::Round((($high + $medium) / $total) * 360, 1)
        $donutBg   = "conic-gradient(var(--red) 0deg ${highDeg}deg, var(--yellow) ${highDeg}deg ${mediumDeg}deg, var(--green) ${mediumDeg}deg 360deg)"
    }
    else {
        $donutBg = "conic-gradient(#263650 0deg 360deg)"
    }

    $categories = @(
        $script:Alerts | Group-Object Category | Sort-Object Count -Descending | Select-Object -First 6
    )

    $barsHtml = ""
    foreach ($category in $categories) {
        $percentage = if ($total -gt 0) { [math]::Round(($category.Count / $total) * 100, 1) } else { 0 }
        $name = ConvertTo-SafeHTML $category.Name
        $barsHtml += @"
        <div class="bar-row">
            <div>$name</div>
            <div class="bar"><div class="bar-fill" style="width:${percentage}%"></div></div>
            <div>$($category.Count)</div>
        </div>
"@
    }
    if ($categories.Count -eq 0) {
        $barsHtml = '<div class="empty">Ainda sem alertas registados.</div>'
    }

    return @"
    <div class="chart-grid">
        <div class="chart-box">
            <div class="chart-title">Distribuicao de Severidade</div>
            <div class="donut" style="background:$donutBg;">
                <div class="donut-center">$total</div>
            </div>
            <div class="legend">
                <span style="--legend:var(--red)">HIGH: $high</span>
                <span style="--legend:var(--yellow)">MEDIUM: $medium</span>
                <span style="--legend:var(--green)">LOW: $low</span>
            </div>
        </div>
        <div class="chart-box">
            <div class="chart-title">Alertas por Categoria</div>
            $barsHtml
        </div>
    </div>
"@
}

# ============================================================
# 12. GERAR TODOS OS RELATORIOS HTML
# ============================================================
function Update-HTMLReports {
    param(
        [object[]]$Processes,
        [object[]]$Network,
        [object[]]$Persistence,
        [object[]]$Sysmon,
        [object[]]$Firewall
    )

    $high   = @($script:Alerts | Where-Object Severity -eq "HIGH").Count
    $medium = @($script:Alerts | Where-Object Severity -eq "MEDIUM").Count
    $low    = @($script:Alerts | Where-Object Severity -eq "LOW").Count

    # DASHBOARD
    $dashboard = @"
    <div class="section">
        <h2>Security Operations Dashboard</h2>
        <div class="section-description">Resumo operacional da monitorizacao local.</div>
        <div class="grid">
            <div class="card"><div class="card-label">Alertas HIGH</div><div class="card-value red">$high</div></div>
            <div class="card"><div class="card-label">Alertas MEDIUM</div><div class="card-value yellow">$medium</div></div>
            <div class="card"><div class="card-label">Alertas LOW</div><div class="card-value green">$low</div></div>
            <div class="card"><div class="card-label">Processos</div><div class="card-value blue">$($Processes.Count)</div></div>
            <div class="card"><div class="card-label">Ligacoes TCP</div><div class="card-value purple">$($Network.Count)</div></div>
            <div class="card"><div class="card-label">Persistencia</div><div class="card-value blue">$($Persistence.Count)</div></div>
            <div class="card"><div class="card-label">Eventos Sysmon</div><div class="card-value green">$($Sysmon.Count)</div></div>
        </div>
    </div>
    <div class="section">
        <h2>Analise Visual</h2>
        $(New-DashboardCharts)
    </div>
    <div class="section">
        <h2>Alertas Mais Recentes</h2>
        $(New-HTMLTable -Data @($script:Alerts | Select-Object -Last 20) -Columns @("Time","Severity","Category","Message","Details") -TableId "dashboardAlerts")
    </div>
    <div class="section">
        <h2>Ligacoes Externas Recentes</h2>
        $(New-HTMLTable -Data @($Network | Select-Object -Last 20) -Columns @("ProcessName","RemoteAddress","RemotePort","Signature","Risk","Reason") -TableId "dashboardNetwork")
    </div>
"@
    Save-HTML $script:Files.Dashboard "Dashboard" $dashboard

    # ALERTAS
    $alertsPage = @"
    <div class="section">
        <h2>Centro de Alertas</h2>
        <div class="section-description">Historico persistente de alertas registados pelo monitor.</div>
        $(New-HTMLTable -Data @($script:Alerts) -Columns @("Time","Severity","Category","Message","Details") -TableId "alertsTable")
    </div>
"@
    Save-HTML $script:Files.Alerts "Alertas" $alertsPage

    # REDE
    $networkPage = @"
    <div class="section">
        <h2>Network Intelligence</h2>
        <div class="section-description">Ligacoes TCP estabelecidas, processo proprietario e classificacao heuristica.</div>
        $(New-HTMLTable -Data $Network -Columns @("Time","ProcessId","ProcessName","Executable","Signature","LocalAddress","LocalPort","RemoteAddress","RemotePort","Risk","Reason") -TableId "networkTable")
    </div>
"@
    Save-HTML $script:Files.Network "Rede" $networkPage

    # PROCESSOS
    $processPage = @"
    <div class="section">
        <h2>Process Explorer</h2>
        <div class="section-description">Processos ativos, processo pai, caminho, assinatura e linha de comandos.</div>
        $(New-HTMLTable -Data $Processes -Columns @("Time","ProcessId","ParentPID","ProcessName","ParentName","Executable","Signature","CommandLine") -TableId "processTable")
    </div>
"@
    Save-HTML $script:Files.Processes "Processos" $processPage

    # PERSISTENCIA
    $persistencePage = @"
    <div class="section">
        <h2>Persistence Monitor</h2>
        <div class="section-description">Run Keys, Startup, servicos, tarefas agendadas e WMI.</div>
        $(New-HTMLTable -Data $Persistence -Columns @("Type","Source","Name","Value") -TableId "persistenceTable")
    </div>
"@
    Save-HTML $script:Files.Persistence "Persistencia" $persistencePage

    # SYSMON
    $sysmonPage = @"
    <div class="section">
        <h2>Sysmon Event Explorer</h2>
        <div class="section-description">Eventos de criacao de processos, rede, DNS, registo e ficheiros.</div>
        $(New-HTMLTable -Data $Sysmon -Columns @("Time","EventId","RecordId","ProcessId","Image","CommandLine","ParentImage","DestinationIp","DestinationPort","QueryName","TargetFilename") -TableId "sysmonTable")
    </div>
"@
    Save-HTML $script:Files.Sysmon "Sysmon" $sysmonPage

    # FIREWALL
    $fwDesc = if ($IncludeFirewall) {
        "Regras de Firewall ativas no sistema."
    } else {
        "Recolha de regras desativada. Execute o script com o parametro -IncludeFirewall para ativar."
    }
    $firewallPage = @"
    <div class="section">
        <h2>Windows Firewall Rules</h2>
        <div class="section-description">$fwDesc</div>
        $(New-HTMLTable -Data $Firewall -Columns @("Name","DisplayName","Direction","Action","Profile") -TableId "firewallTable")
    </div>
"@
    Save-HTML $script:Files.Firewall "Firewall" $firewallPage
}

# ============================================================
# 13. LOOP PRINCIPAL DE EXECUCAO
# ============================================================
$firstRun = $true
Write-Host "SOC Monitor V6.1 iniciado. Diretorio de saida: $OutputPath" -ForegroundColor Cyan

while ($true) {
    $scanStart = Get-Date
    Write-Host "[$($scanStart.ToString('HH:mm:ss'))] A recolher telemetria..." -ForegroundColor DarkGray

    $processes   = Get-ProcessInventory
    $network     = Get-NetworkInventory -Processes $processes
    $persistence = Get-PersistenceInventory
    Compare-PersistenceBaseline -Current $persistence
    $sysmon      = Get-SysmonInventory
    $firewall    = Get-FirewallInventory

    Update-HTMLReports -Processes $processes -Network $network -Persistence $persistence -Sysmon $sysmon -Firewall $firewall

    $script:LastScan = $scanStart
    Save-SOCState

    if ($firstRun -and $OpenDashboard) {
        Start-Process $script:Files.Dashboard
        $firstRun = $false
    }

    if ($Once) {
        Write-Host "Execucao unica concluida." -ForegroundColor Green
        break
    }

    Start-Sleep -Seconds $IntervalSeconds
}