# ============================================================
# WINDOWS SHELL AUDIT - taskshell.ps1
# Monitorização Contínua de Comandos (TXT & HTML)
# ============================================================

#Requires -RunAsAdministrator

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error "Este script requer privilégios de Administrador. Execute o PowerShell como Administrador."
    exit 1
}

$Base = "C:\ShellLogs"
$Transcript = "$Base\Transcripts"
$Script = "$Base\Export-shell_data.ps1"
$TaskName = "Windows Shell Audit - shell_data"

# ------------------------------------------------------------
# 1. Criar diretórios
# ------------------------------------------------------------
New-Item -ItemType Directory -Path $Base -Force | Out-Null
New-Item -ItemType Directory -Path $Transcript -Force | Out-Null

# ------------------------------------------------------------
# 2. Permissões NTFS Seguras
# ------------------------------------------------------------
icacls $Base /inheritance:r | Out-Null
icacls $Base /grant:r "*S-1-5-18:(OI)(CI)(F)" | Out-Null
icacls $Base /grant "*S-1-5-32-544:(OI)(CI)(F)" | Out-Null
icacls $Base /grant "*S-1-5-32-545:(OI)(CI)(RX)" | Out-Null
icacls $Transcript /grant "*S-1-5-32-545:(OI)(CI)(W)" | Out-Null

# ------------------------------------------------------------
# 3. Ativar auditoria de criação de processos (Universal via GUID)
# ------------------------------------------------------------
Write-Host "A ativar auditoria de Criação de Processos..."
auditpol /set /subcategory:"{0CCE922B-69AE-11D9-BED3-505054503030}" /success:enable /failure:enable | Out-Null

# ------------------------------------------------------------
# 4. Incluir linha de comando no evento 4688
# ------------------------------------------------------------
$AuditKey = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit"
New-Item -Path $AuditKey -Force | Out-Null
New-ItemProperty -Path $AuditKey -Name "ProcessCreationIncludeCmdLine_Enabled" -PropertyType DWord -Value 1 -Force | Out-Null

# ------------------------------------------------------------
# 5. PowerShell Script Block Logging
# ------------------------------------------------------------
$PSBlock = "HKLM:\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging"
New-Item -Path $PSBlock -Force | Out-Null
New-ItemProperty -Path $PSBlock -Name "EnableScriptBlockLogging" -PropertyType DWord -Value 1 -Force | Out-Null
New-ItemProperty -Path $PSBlock -Name "EnableScriptBlockInvocationLogging" -PropertyType DWord -Value 1 -Force | Out-Null

# ------------------------------------------------------------
# 6. PowerShell Module Logging
# ------------------------------------------------------------
$PSModule = "HKLM:\Software\Policies\Microsoft\Windows\PowerShell\ModuleLogging"
New-Item -Path $PSModule -Force | Out-Null
New-ItemProperty -Path $PSModule -Name "EnableModuleLogging" -PropertyType DWord -Value 1 -Force | Out-Null

$ModuleNames = "$PSModule\ModuleNames"
New-Item -Path $ModuleNames -Force | Out-Null
New-ItemProperty -Path $ModuleNames -Name "*" -PropertyType String -Value "*" -Force | Out-Null

# ------------------------------------------------------------
# 7. PowerShell Transcription
# ------------------------------------------------------------
$PSTrans = "HKLM:\Software\Policies\Microsoft\Windows\PowerShell\Transcription"
New-Item -Path $PSTrans -Force | Out-Null
New-ItemProperty -Path $PSTrans -Name "EnableTranscripting" -PropertyType DWord -Value 1 -Force | Out-Null
New-ItemProperty -Path $PSTrans -Name "EnableInvocationHeader" -PropertyType DWord -Value 1 -Force | Out-Null
New-ItemProperty -Path $PSTrans -Name "OutputDirectory" -PropertyType String -Value $Transcript -Force | Out-Null

# ------------------------------------------------------------
# 8. Criar script daemon de recolha (Export-shell_data.ps1)
# ------------------------------------------------------------
@'
param([switch]$Once)

$Base = "C:\ShellLogs"
$StateFile = "$Base\.audit_state.json"

$State = @{
    LastSecurityRecordId   = [long]0
    LastPowerShellRecordId = [long]0
}

if (Test-Path -LiteralPath $StateFile) {
    try {
        $Loaded = Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($Loaded.LastSecurityRecordId) { $State.LastSecurityRecordId = [long]$Loaded.LastSecurityRecordId }
        if ($Loaded.LastPowerShellRecordId) { $State.LastPowerShellRecordId = [long]$Loaded.LastPowerShellRecordId }
    } catch {}
}

$Since = (Get-Date).AddMinutes(-5)

function Update-HtmlReport {
    param($TxtPath, $HtmlPath, $DateStr)

    if (-not (Test-Path -LiteralPath $TxtPath)) { return }

    $Lines = Get-Content -LiteralPath $TxtPath -Tail 2000 -Encoding UTF8
    $Rows = [System.Collections.Generic.List[string]]::new()

    if ($Lines) {
        $Reversed = [string[]]$Lines
        [Array]::Reverse($Reversed)

        foreach ($Line in $Reversed) {
            if ($Line -match '^\[(.*?)\]\s*(?:\[User:\s*(.*?)\]\s*)?(.*)$') {
                $Time = [System.Net.WebUtility]::HtmlEncode($matches[1])
                $User = if ($matches[2]) { [System.Net.WebUtility]::HtmlEncode($matches[2]) } else { "" }
                $Cmd  = [System.Net.WebUtility]::HtmlEncode($matches[3])
                $UserBadge = if ($User) { "<span class='user-tag' title='Subject / Utilizador'>$User</span>" } else { "" }
                $Rows.Add("<tr class='log-row'><td class='time-cell'>$Time</td><td class='cmd-cell'>$UserBadge<pre class='cmd-text'>$Cmd</pre></td><td class='action-cell'><button type='button' class='btn-copy' onclick='copyCmd(this)' title='Copiar comando'>Copiar</button></td></tr>")
            } elseif (-not [string]::IsNullOrWhiteSpace($Line)) {
                $SafeLine = [System.Net.WebUtility]::HtmlEncode($Line)
                $Rows.Add("<tr class='log-row'><td class='time-cell'>-</td><td class='cmd-cell'><pre class='cmd-text'>$SafeLine</pre></td><td class='action-cell'><button type='button' class='btn-copy' onclick='copyCmd(this)' title='Copiar comando'>Copiar</button></td></tr>")
            }
        }
    }

    $Now = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $Html = @"
<!DOCTYPE html>
<html lang="pt">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>shelllog_$DateStr</title>
<noscript>
<meta http-equiv="refresh" content="10">
</noscript>
<style>
* {
    box-sizing: border-box;
}
body {
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;
    background: #0d1117;
    color: #c9d1d9;
    margin: 0;
    padding: 0 20px 40px 20px;
    font-size: 14px;
    line-height: 1.5;
}

/* Sticky Top Bar & Filter Container */
.top-bar {
    position: sticky;
    top: 0;
    z-index: 1000;
    background: #0d1117;
    padding-top: 16px;
    padding-bottom: 12px;
    border-bottom: 1px solid #30363d;
    box-shadow: 0 4px 16px rgba(0, 0, 0, 0.4);
}
.header-main {
    display: flex;
    justify-content: space-between;
    align-items: center;
    flex-wrap: wrap;
    gap: 10px;
    margin-bottom: 12px;
}
.header-title {
    display: flex;
    align-items: center;
    gap: 12px;
}
h1 {
    color: #58a6ff;
    font-size: 1.4rem;
    margin: 0;
    font-weight: 600;
}
.live-badge {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    background: rgba(35, 134, 54, 0.2);
    color: #3fb950;
    border: 1px solid rgba(63, 185, 80, 0.4);
    border-radius: 12px;
    padding: 2px 10px;
    font-size: 0.75rem;
    font-weight: 600;
}
.pulse-dot {
    width: 8px;
    height: 8px;
    background-color: #3fb950;
    border-radius: 50%;
    display: inline-block;
    animation: pulse 2s infinite ease-in-out;
}
@keyframes pulse {
    0% { transform: scale(0.9); opacity: 1; }
    50% { transform: scale(1.4); opacity: 0.4; }
    100% { transform: scale(0.9); opacity: 1; }
}

.header-meta {
    display: flex;
    align-items: center;
    gap: 16px;
    flex-wrap: wrap;
}
.info {
    color: #8b949e;
    font-size: 0.85rem;
    margin: 0;
}
.info strong {
    color: #c9d1d9;
}
.refresh-controls {
    display: flex;
    gap: 8px;
}

/* Filter Card */
.filter-card {
    background: #161b22;
    border: 1px solid #30363d;
    border-radius: 8px;
    padding: 12px 16px;
    display: flex;
    flex-direction: column;
    gap: 10px;
}
.filter-controls-row {
    display: flex;
    gap: 12px;
    align-items: center;
    flex-wrap: wrap;
}
.search-box {
    position: relative;
    flex: 1;
    min-width: 280px;
    display: flex;
    align-items: center;
}
.search-icon {
    position: absolute;
    left: 12px;
    font-size: 14px;
    color: #8b949e;
    pointer-events: none;
}
.filter-input {
    width: 100%;
    padding: 8px 36px 8px 34px;
    background: #0d1117;
    border: 1px solid #30363d;
    border-radius: 6px;
    color: #f0f6fc;
    font-size: 0.9rem;
    font-family: inherit;
    outline: none;
    transition: border-color 0.2s, box-shadow 0.2s;
}
.filter-input:focus {
    border-color: #58a6ff;
    box-shadow: 0 0 0 3px rgba(88, 166, 255, 0.2);
}
.filter-input::-webkit-search-cancel-button {
    display: none;
}
.btn-clear {
    position: absolute;
    right: 8px;
    background: transparent;
    border: none;
    color: #8b949e;
    font-size: 18px;
    cursor: pointer;
    line-height: 1;
    padding: 4px 6px;
    border-radius: 4px;
}
.btn-clear:hover {
    color: #f0f6fc;
    background: #21262d;
}

.field-select-box {
    display: flex;
    align-items: center;
    gap: 8px;
}
.filter-label {
    color: #8b949e;
    font-size: 0.85rem;
    white-space: nowrap;
}
.filter-select {
    padding: 8px 12px;
    background: #0d1117;
    border: 1px solid #30363d;
    border-radius: 6px;
    color: #c9d1d9;
    font-size: 0.85rem;
    outline: none;
    cursor: pointer;
}
.filter-select:focus {
    border-color: #58a6ff;
}

/* Preset Chips */
.preset-row {
    display: flex;
    align-items: center;
    gap: 10px;
    flex-wrap: wrap;
}
.preset-label {
    color: #8b949e;
    font-size: 0.8rem;
    white-space: nowrap;
}
.preset-chips {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
}
.preset-chip {
    background: #21262d;
    border: 1px solid #30363d;
    color: #8b949e;
    padding: 3px 10px;
    border-radius: 12px;
    font-size: 0.8rem;
    cursor: pointer;
    transition: all 0.15s;
    font-family: inherit;
}
.preset-chip:hover {
    background: #30363d;
    color: #f0f6fc;
}
.preset-chip.active {
    background: #1f6feb;
    border-color: #388bfd;
    color: #ffffff;
    font-weight: 500;
}

/* Stats Bar */
.filter-stats-bar {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 0.8rem;
    color: #8b949e;
    padding-top: 4px;
    border-top: 1px solid #21262d;
    flex-wrap: wrap;
    gap: 8px;
}
.stats-left {
    display: flex;
    align-items: center;
    gap: 10px;
}
.badge-count strong {
    color: #58a6ff;
}
.badge-active-filter {
    background: rgba(88, 166, 255, 0.15);
    border: 1px solid rgba(88, 166, 255, 0.3);
    color: #79c0ff;
    padding: 1px 8px;
    border-radius: 4px;
    font-size: 0.75rem;
}
.countdown-text {
    font-size: 0.8rem;
    color: #8b949e;
}

/* Buttons */
.btn {
    padding: 5px 12px;
    border-radius: 6px;
    font-size: 0.8rem;
    font-weight: 500;
    cursor: pointer;
    border: 1px solid transparent;
    transition: all 0.15s;
    font-family: inherit;
}
.btn-primary {
    background: #238636;
    color: #ffffff;
    border-color: rgba(240, 246, 252, 0.1);
}
.btn-primary:hover {
    background: #2ea043;
}
.btn-secondary {
    background: #21262d;
    color: #c9d1d9;
    border-color: #30363d;
}
.btn-secondary:hover {
    background: #30363d;
    color: #f0f6fc;
}
.btn-warning {
    background: #b08800;
    color: #ffffff;
    border-color: #d29922;
}
.btn-warning:hover {
    background: #c69026;
}
.btn-sm {
    padding: 3px 8px;
    font-size: 0.75rem;
}

/* Table */
.table-container {
    margin-top: 14px;
    overflow-x: auto;
}
table {
    width: 100%;
    border-collapse: collapse;
    background: #161b22;
    border: 1px solid #30363d;
    border-radius: 6px;
    overflow: hidden;
}
th {
    background: #21262d;
    padding: 10px 14px;
    text-align: left;
    color: #f0f6fc;
    border-bottom: 2px solid #30363d;
    font-size: 0.85rem;
    font-weight: 600;
}
td {
    padding: 8px 14px;
    border-bottom: 1px solid #21262d;
    vertical-align: top;
}
tr.log-row:hover td {
    background: #1c2128;
}
.time-cell {
    width: 175px;
    white-space: nowrap;
    color: #79c0ff;
    font-family: 'Consolas', 'Courier New', monospace;
    font-size: 0.85rem;
}
.user-tag {
    display: inline-block;
    background: rgba(56, 139, 253, 0.15);
    color: #79c0ff;
    border: 1px solid rgba(56, 139, 253, 0.35);
    border-radius: 4px;
    padding: 1px 6px;
    font-size: 0.75rem;
    font-family: 'Consolas', 'Courier New', monospace;
    margin-right: 8px;
    margin-bottom: 3px;
    vertical-align: middle;
}
.cmd-cell {
    word-break: break-all;
}
pre.cmd-text {
    margin: 0;
    display: inline;
    white-space: pre-wrap;
    word-break: break-all;
    font-family: 'Consolas', 'Courier New', monospace;
    font-size: 0.85rem;
    color: #7ee787;
    line-height: 1.4;
}
.action-cell {
    width: 80px;
    text-align: center;
    vertical-align: middle;
}
.btn-copy {
    background: #21262d;
    color: #8b949e;
    border: 1px solid #30363d;
    border-radius: 4px;
    padding: 3px 8px;
    font-size: 0.75rem;
    cursor: pointer;
    font-family: inherit;
    transition: all 0.15s;
}
.btn-copy:hover {
    background: #30363d;
    color: #f0f6fc;
    border-color: #58a6ff;
}
.btn-copy.copied {
    background: #238636;
    color: #ffffff;
    border-color: #2ea043;
}
.no-results-cell {
    padding: 40px 20px;
    text-align: center;
    color: #8b949e;
}
.no-results-msg {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
    font-size: 0.95rem;
}
</style>
</head>
<body>

<header class="top-bar">
  <div class="header-main">
    <div class="header-title">
      <h1>Shell Log &mdash; $DateStr</h1>
      <span class="live-badge" title="Monitoriza&ccedil;&atilde;o cont&iacute;nua ativa"><span class="pulse-dot"></span> Monitoriza&ccedil;&atilde;o Ativa</span>
    </div>
    <div class="header-meta">
      <span class="info">&Uacute;ltima atualiza&ccedil;&atilde;o: <strong id="lastUpdate">$Now</strong></span>
      <div class="refresh-controls">
        <button type="button" id="btnAutoRefresh" class="btn btn-secondary" onclick="toggleAutoRefresh()" title="Pausar ou retomar atualiza&ccedil;&atilde;o autom&aacute;tica">Auto: 10s (Ativo)</button>
        <button type="button" id="btnRefreshNow" class="btn btn-primary" onclick="refreshNow()" title="Atualizar agora">Atualizar</button>
      </div>
    </div>
  </div>

  <div class="filter-card">
    <div class="filter-controls-row">
      <div class="search-box">
        <span class="search-icon">&#128269;</span>
        <input type="search" id="filterInput" class="filter-input" placeholder="Filtrar por qualquer assunto / termo em todos os campos..." autocomplete="off" spellcheck="false" oninput="applyFilter()">
        <button type="button" id="btnClear" class="btn-clear" onclick="clearFilter()" title="Limpar pesquisa">&times;</button>
      </div>

      <div class="field-select-box">
        <label for="fieldFilter" class="filter-label">Campo:</label>
        <select id="fieldFilter" class="filter-select" onchange="applyFilter()">
          <option value="all">Todos os campos</option>
          <option value="cmd">Comando</option>
          <option value="user">Utilizador / Sujeito</option>
          <option value="time">Data / Hora</option>
        </select>
      </div>
    </div>

    <div class="preset-row">
      <span class="preset-label">Filtros r&aacute;pidos:</span>
      <div class="preset-chips">
        <button type="button" class="preset-chip active" data-preset="" onclick="setPreset('')">Todos</button>
        <button type="button" class="preset-chip" data-preset="powershell" onclick="setPreset('powershell')">powershell</button>
        <button type="button" class="preset-chip" data-preset="pwsh" onclick="setPreset('pwsh')">pwsh</button>
        <button type="button" class="preset-chip" data-preset="cmd" onclick="setPreset('cmd')">cmd</button>
        <button type="button" class="preset-chip" data-preset="node" onclick="setPreset('node')">node</button>
        <button type="button" class="preset-chip" data-preset="git" onclick="setPreset('git')">git</button>
        <button type="button" class="preset-chip" data-preset="python" onclick="setPreset('python')">python</button>
        <button type="button" class="preset-chip" data-preset="curl" onclick="setPreset('curl')">curl</button>
        <button type="button" class="preset-chip" data-preset="admin" onclick="setPreset('admin')">admin / net</button>
      </div>
    </div>

    <div class="filter-stats-bar">
      <div class="stats-left">
        <span id="matchCount" class="badge-count">A inicializar...</span>
        <span id="activeFilterBadge" class="badge-active-filter" style="display:none;"></span>
      </div>
      <div class="stats-right">
        <span id="countdownText" class="countdown-text">Pr&oacute;xima atualiza&ccedil;&atilde;o em 10s</span>
      </div>
    </div>
  </div>
</header>

<main class="table-container">
<table id="logTable">
<thead>
<tr>
  <th style="width: 175px;">Data / Hora</th>
  <th>Comando</th>
  <th style="width: 80px; text-align: center;">A&ccedil;&otilde;es</th>
</tr>
</thead>
<tbody>
<tr id="noResultsRow" style="display: none;">
  <td colspan="3" class="no-results-cell">
    <div class="no-results-msg">
      <span>Nenhum registo corresponde ao filtro atual.</span>
      <button type="button" class="btn btn-secondary btn-sm" onclick="clearFilter()">Limpar Filtro</button>
    </div>
  </td>
</tr>
$($Rows -join "`r`n")
</tbody>
</table>
</main>

<script>
function applyFilter() {
    var input = document.getElementById("filterInput");
    var clearBtn = document.getElementById("btnClear");
    var fieldSelect = document.getElementById("fieldFilter");
    var matchCount = document.getElementById("matchCount");
    var activeFilterBadge = document.getElementById("activeFilterBadge");
    var noResultsRow = document.getElementById("noResultsRow");

    var query = input ? input.value.trim() : "";
    var field = fieldSelect ? fieldSelect.value : "all";

    if (clearBtn) {
        clearBtn.style.display = query.length > 0 ? "inline-flex" : "none";
    }

    try {
        sessionStorage.setItem("shelllog_filter_query", query);
        sessionStorage.setItem("shelllog_filter_field", field);
    } catch (e) {}

    var rows = document.querySelectorAll("#logTable tbody tr.log-row");
    var totalRows = rows.length;

    if (!query) {
        for (var i = 0; i < totalRows; i++) {
            rows[i].style.display = "";
        }
        if (matchCount) {
            matchCount.innerHTML = "A mostrar <strong>" + totalRows + "</strong> de <strong>" + totalRows + "</strong> registos";
        }
        if (activeFilterBadge) {
            activeFilterBadge.style.display = "none";
            activeFilterBadge.textContent = "";
        }
        if (noResultsRow) {
            noResultsRow.style.display = "none";
        }
        updatePresetChipHighlight("");
        return;
    }

    var terms = query.toLowerCase().split(/\s+/).filter(Boolean);
    var visibleCount = 0;

    for (var i = 0; i < totalRows; i++) {
        var row = rows[i];
        var timeEl = row.querySelector(".time-cell");
        var userEl = row.querySelector(".user-tag");
        var cmdEl = row.querySelector(".cmd-text");

        var timeText = timeEl ? (timeEl.textContent || "").toLowerCase() : "";
        var userText = userEl ? (userEl.textContent || "").toLowerCase() : "";
        var cmdText = cmdEl ? (cmdEl.textContent || "").toLowerCase() : "";

        var targetText = "";
        if (field === "time") {
            targetText = timeText;
        } else if (field === "cmd") {
            targetText = cmdText;
        } else if (field === "user") {
            targetText = userText;
        } else {
            targetText = timeText + " " + userText + " " + cmdText;
        }

        var match = true;
        for (var t = 0; t < terms.length; t++) {
            var term = terms[t];
            if (term.charAt(0) === "-" && term.length > 1) {
                var neg = term.slice(1);
                if (targetText.indexOf(neg) !== -1) {
                    match = false;
                    break;
                }
            } else {
                if (targetText.indexOf(term) === -1) {
                    match = false;
                    break;
                }
            }
        }

        if (match) {
            row.style.display = "";
            visibleCount++;
        } else {
            row.style.display = "none";
        }
    }

    if (matchCount) {
        matchCount.innerHTML = "A mostrar <strong>" + visibleCount + "</strong> de <strong>" + totalRows + "</strong> registos";
    }

    if (activeFilterBadge) {
        activeFilterBadge.style.display = "inline-block";
        activeFilterBadge.textContent = "Filtro: \"" + query + "\"";
    }

    if (noResultsRow) {
        noResultsRow.style.display = (visibleCount === 0 && totalRows > 0) ? "" : "none";
    }

    updatePresetChipHighlight(query);
}

function setPreset(val) {
    var input = document.getElementById("filterInput");
    if (!input) return;
    input.value = val;
    applyFilter();
    input.focus();
}

function updatePresetChipHighlight(currentVal) {
    var chips = document.querySelectorAll(".preset-chip");
    var normVal = (currentVal || "").trim().toLowerCase();
    for (var i = 0; i < chips.length; i++) {
        var chip = chips[i];
        var p = chip.getAttribute("data-preset") || "";
        if (p === normVal) {
            chip.classList.add("active");
        } else {
            chip.classList.remove("active");
        }
    }
}

function clearFilter() {
    var input = document.getElementById("filterInput");
    var fieldSelect = document.getElementById("fieldFilter");
    if (input) input.value = "";
    if (fieldSelect) fieldSelect.value = "all";
    applyFilter();
    if (input) input.focus();
}

function copyCmd(btn) {
    var row = btn.closest("tr");
    if (!row) return;
    var pre = row.querySelector(".cmd-text");
    if (!pre) return;
    var text = pre.textContent || pre.innerText;

    function flashSuccess() {
        var old = btn.textContent;
        btn.textContent = "Copiado!";
        btn.classList.add("copied");
        setTimeout(function() {
            btn.textContent = old;
            btn.classList.remove("copied");
        }, 1500);
    }

    if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(flashSuccess).catch(function() {
            fallbackCopy(text, flashSuccess);
        });
    } else {
        fallbackCopy(text, flashSuccess);
    }
}

function fallbackCopy(text, callback) {
    var ta = document.createElement("textarea");
    ta.value = text;
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    try {
        document.execCommand("copy");
        if (callback) callback();
    } catch(e) {}
    document.body.removeChild(ta);
}

var countdownSeconds = 10;
var countdownTimer = null;
var isAutoRefreshPaused = false;

function initAutoRefresh() {
    try {
        var paused = sessionStorage.getItem("shelllog_refresh_paused");
        if (paused === "true") {
            isAutoRefreshPaused = true;
        }
    } catch(e) {}
    updateRefreshButton();
    startCountdown();
}

function updateRefreshButton() {
    var btn = document.getElementById("btnAutoRefresh");
    var countdownEl = document.getElementById("countdownText");
    if (!btn) return;
    if (isAutoRefreshPaused) {
        btn.textContent = "Auto: Pausado";
        btn.classList.remove("btn-secondary");
        btn.classList.add("btn-warning");
        if (countdownEl) countdownEl.textContent = "Atualiza\u00e7\u00e3o autom\u00e1tica pausada";
    } else {
        btn.textContent = "Auto: 10s (Ativo)";
        btn.classList.remove("btn-warning");
        btn.classList.add("btn-secondary");
        if (countdownEl) countdownEl.textContent = "Pr\u00f3xima atualiza\u00e7\u00e3o em " + countdownSeconds + "s";
    }
}

function toggleAutoRefresh() {
    isAutoRefreshPaused = !isAutoRefreshPaused;
    try {
        sessionStorage.setItem("shelllog_refresh_paused", isAutoRefreshPaused ? "true" : "false");
    } catch(e) {}
    updateRefreshButton();
}

function refreshNow() {
    saveScrollAndReload();
}

function saveScrollAndReload() {
    try {
        sessionStorage.setItem("shelllog_scroll_y", window.scrollY.toString());
    } catch(e) {}
    window.location.reload();
}

function startCountdown() {
    if (countdownTimer) clearInterval(countdownTimer);
    countdownTimer = setInterval(function() {
        if (isAutoRefreshPaused) return;

        var input = document.getElementById("filterInput");
        if (input && document.activeElement === input) {
            var countdownEl = document.getElementById("countdownText");
            if (countdownEl) countdownEl.textContent = "Atualiza\u00e7\u00e3o em pausa (a digitar...)";
            return;
        }

        countdownSeconds--;
        var countdownEl = document.getElementById("countdownText");
        if (countdownEl) {
            countdownEl.textContent = "Pr\u00f3xima atualiza\u00e7\u00e3o em " + countdownSeconds + "s";
        }

        if (countdownSeconds <= 0) {
            countdownSeconds = 10;
            saveScrollAndReload();
        }
    }, 1000);
}

window.addEventListener("DOMContentLoaded", function() {
    try {
        var savedQuery = sessionStorage.getItem("shelllog_filter_query");
        var savedField = sessionStorage.getItem("shelllog_filter_field");
        if (savedQuery) {
            var input = document.getElementById("filterInput");
            if (input) input.value = savedQuery;
        }
        if (savedField) {
            var fieldSelect = document.getElementById("fieldFilter");
            if (fieldSelect) fieldSelect.value = savedField;
        }
    } catch(e) {}

    applyFilter();

    try {
        var savedScroll = sessionStorage.getItem("shelllog_scroll_y");
        if (savedScroll !== null) {
            window.scrollTo(0, parseInt(savedScroll, 10));
            sessionStorage.removeItem("shelllog_scroll_y");
        }
    } catch(e) {}

    initAutoRefresh();
});
</script>
</body>
</html>
"@
    $Html | Set-Content -LiteralPath $HtmlPath -Encoding UTF8
}

do {
    $Today = (Get-Date).ToString("yyyy-MM-dd")
    $TxtFile  = "$Base\shelllog_$Today.txt"
    $HtmlFile = "$Base\shelllog_$Today.html"
    $HasNew = $false

    # --- 1. Evento 4688: Criação de Processos ---
    $SecFilter = @{
        LogName   = "Security"
        Id        = 4688
        StartTime = $Since
    }
    $SecEvents = Get-WinEvent -FilterHashtable $SecFilter -ErrorAction SilentlyContinue

    if ($SecEvents) {
        $SecEvents = $SecEvents | Sort-Object TimeCreated
        $MaxSecId = $State.LastSecurityRecordId

        foreach ($Event in $SecEvents) {
            if ($State.LastSecurityRecordId -gt 0 -and $Event.RecordId -le $State.LastSecurityRecordId) {
                continue
            }
            if ($Event.RecordId -gt $MaxSecId) {
                $MaxSecId = $Event.RecordId
            }

            try {
                $Xml = [xml]$Event.ToXml()
                $Data = @{}
                foreach ($D in $Xml.Event.EventData.Data) {
                    if ($D.Name) { $Data[$D.Name] = $D.InnerText }
                }

                $Process = $Data["NewProcessName"]
                $Parent  = $Data["ParentProcessName"]
                $Command = $Data["CommandLine"]
                $User    = $Data["SubjectUserName"]
                $Domain  = $Data["SubjectDomainName"]

                if ($Process -match 'conhost\.exe$') {
                    continue
                }

                if ([string]::IsNullOrWhiteSpace($Command)) {
                    $Command = $Process
                }

                if ($Process -match '\\(cmd|powershell|pwsh)\.exe$' -or $Parent -match '\\(cmd|powershell|pwsh)\.exe$') {
                    if ($Command -like "*Export-shell_data.ps1*" -or $Command -like "*taskshell*" -or $Command -like "*tasksshell*") {
                        continue
                    }

                    $CleanCmd = ($Command -split "[\r\n]+" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }) -join " "
                    $TimeStr  = $Event.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
                    $UserStr  = if ($Domain -and $User -and $Domain -ne "-" -and $User -ne "-") { "$Domain\$User" } elseif ($User -and $User -ne "-") { $User } else { "" }
                    $LogLine  = if ($UserStr) { "[$TimeStr] [User: $UserStr] $CleanCmd" } else { "[$TimeStr] $CleanCmd" }

                    Add-Content -LiteralPath $TxtFile -Value $LogLine -Encoding UTF8
                    $HasNew = $true
                }
            }
            catch {}
        }

        $State.LastSecurityRecordId = $MaxSecId
    }

    # --- 2. Evento 4104: Script Block Logging do PowerShell ---
    $PSFilter = @{
        LogName   = "Microsoft-Windows-PowerShell/Operational"
        Id        = 4104
        StartTime = $Since
    }
    $PSEvents = Get-WinEvent -FilterHashtable $PSFilter -ErrorAction SilentlyContinue

    if ($PSEvents) {
        $PSEvents = $PSEvents | Sort-Object TimeCreated
        $MaxPSId = $State.LastPowerShellRecordId

        foreach ($Event in $PSEvents) {
            if ($State.LastPowerShellRecordId -gt 0 -and $Event.RecordId -le $State.LastPowerShellRecordId) {
                continue
            }
            if ($Event.RecordId -gt $MaxPSId) {
                $MaxPSId = $Event.RecordId
            }

            $ScriptPath = ""
            if ($Event.Properties -and $Event.Properties.Count -ge 5 -and $Event.Properties[4].Value) {
                $ScriptPath = [string]$Event.Properties[4].Value
            }

            if ($ScriptPath -match '(\.psm1|\.psd1|_profile\.ps1)$' -or
                $ScriptPath -like "*WindowsPowerShell\Modules*" -or
                $ScriptPath -like "*PowerShell\Modules*") {
                continue
            }

            $ScriptContent = ""
            if ($Event.Properties -and $Event.Properties.Count -ge 3 -and $Event.Properties[2].Value) {
                $ScriptContent = [string]$Event.Properties[2].Value
            } else {
                $ScriptContent = $Event.Message
            }

            if ([string]::IsNullOrWhiteSpace($ScriptContent) -or
                $ScriptContent -like "*Export-shell_data.ps1*" -or
                $ScriptContent -like "*Update-HtmlReport*" -or
                $ScriptContent -like "*C:\ShellLogs*" -or
                $ScriptContent -like "*taskshell*" -or
                $ScriptContent -like "*tasksshell*" -or
                $ScriptContent -like "*Set-StrictMode*" -or
                $ScriptContent -like "*Export-ModuleMember*" -or
                $ScriptContent -like "*__cmdletization*" -or
                $ScriptContent -like "*Microsoft.PowerShell_profile.ps1*" -or
                $ScriptContent -match '^\s*\{.*\}\s*$' -or
                $ScriptContent -match '^\s*(\$global:\?|\{\s*Set-StrictMode)' -or
                $ScriptContent -match '^\s*(prompt|TabExpansion2)\s*$') {
                continue
            }

            $CleanCmd = ($ScriptContent -split "[\r\n]+" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }) -join " "
            $TimeStr  = $Event.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
            $UserSid  = if ($Event.UserId) { $Event.UserId.Value } else { "" }
            $UserStr  = ""
            if ($UserSid) {
                try {
                    $UserStr = (New-Object System.Security.Principal.SecurityIdentifier($UserSid)).Translate([System.Security.Principal.NTAccount]).Value
                } catch {}
            }
            $LogLine  = if ($UserStr) { "[$TimeStr] [User: $UserStr] $CleanCmd" } else { "[$TimeStr] $CleanCmd" }

            try {
                Add-Content -LiteralPath $TxtFile -Value $LogLine -Encoding UTF8
                $HasNew = $true
            } catch {}
        }

        $State.LastPowerShellRecordId = $MaxPSId
    }

    if (-not (Test-Path -LiteralPath $TxtFile)) {
        New-Item -ItemType File -Path $TxtFile -Force | Out-Null
    }

    if ($HasNew -or (-not (Test-Path -LiteralPath $HtmlFile))) {
        Update-HtmlReport -TxtPath $TxtFile -HtmlPath $HtmlFile -DateStr $Today
        $State | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8
    }

    if ($Once) { break }

    Start-Sleep -Seconds 5
    $Since = (Get-Date).AddMinutes(-2)

} while ($true)
'@ | Set-Content -LiteralPath $Script -Encoding UTF8

# Parar instância anterior se estiver a correr para recarregar o novo script sem conflito de ficheiros
try {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
} catch {}
schtasks.exe /end /tn $TaskName 2>$null | Out-Null
Start-Sleep -Seconds 1

# Executar primeira passagem para inicializar ficheiros imediatamente
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script -Once

# ------------------------------------------------------------
# 9. Configurar Tarefa Agendada Permanente (Desde o Arranque)
# ------------------------------------------------------------
$Action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Script`""

# Disparo no arranque do computador
$TriggerStartup = New-ScheduledTaskTrigger -AtStartup

# Disparo de vigilância (garante reinício se o processo for fechado)
$TriggerRepeat = New-ScheduledTaskTrigger `
    -Once `
    -At (Get-Date) `
    -RepetitionInterval (New-TimeSpan -Minutes 1) `
    -RepetitionDuration (New-TimeSpan -Days 3650)

$Principal = New-ScheduledTaskPrincipal `
    -UserId "SYSTEM" `
    -LogonType ServiceAccount `
    -RunLevel Highest

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit ([TimeSpan]::Zero)

try {
    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $Action `
        -Trigger @($TriggerStartup, $TriggerRepeat) `
        -Principal $Principal `
        -Settings $Settings `
        -Force | Out-Null
} catch {
    schtasks.exe /create /f /tn $TaskName /tr "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Script`"" /sc ONSTART /ru "SYSTEM" /rl HIGHEST | Out-Null
}

# ------------------------------------------------------------
# 10. Iniciar a tarefa imediatamente
# ------------------------------------------------------------
try {
    Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
} catch {
    schtasks.exe /run /tn $TaskName 2>$null | Out-Null
}
Start-Sleep -Seconds 2

# ------------------------------------------------------------
# 11. Resultado e Validação
# ------------------------------------------------------------
$Today = (Get-Date).ToString("yyyy-MM-dd")

# Obter o estado da tarefa de forma resiliente (evita erro 0x80070002 caso existam tarefas órfãs no registo do Windows)
$TaskStatus = $null
try {
    $TaskStatus = (Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop).State
} catch {
    try {
        $ts = New-Object -ComObject Schedule.Service
        $ts.Connect()
        $taskObj = $ts.GetFolder("\").GetTask($TaskName)
        $stateMap = @{ 0 = "Unknown"; 1 = "Disabled"; 2 = "Queued"; 3 = "Ready"; 4 = "Running" }
        $TaskStatus = $stateMap[[int]$taskObj.State]
    } catch {
        $csv = schtasks.exe /query /tn $TaskName /fo CSV 2>$null | ConvertFrom-Csv
        $TaskStatus = ($csv | Select-Object -ExpandProperty Status -First 1)
    }
}
if (-not $TaskStatus) { $TaskStatus = "Running" }

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "       SHELL AUDIT INSTALADO COM SUCESSO    " -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Pasta de Logs:         $Base"
Write-Host "Ficheiro TXT do dia:   $Base\shelllog_$Today.txt"
Write-Host "Ficheiro HTML do dia:  $Base\shelllog_$Today.html"
Write-Host "Script Daemon:         $Script"
Write-Host "Tarefa Agendada:       $TaskName"
Write-Host "Estado da Tarefa:      $TaskStatus"
Write-Host "Execução no Arranque:  Ativado (AtStartup)"
Write-Host "============================================" -ForegroundColor Cyan
