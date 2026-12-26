#Requires -Version 5.1
<#
    FlashGuard v7 "Obsidian" - contesto, reintegro, soppressione all'origine
    Comandi: report discover live arm disarm mode suppress unsuppress restore undo promote veto prune explain simulate selftest doctor export status
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('report','discover','live','arm','disarm','mode','suppress','unsuppress','restore','undo','promote','veto','prune','explain','simulate','selftest','doctor','export','status')]
    [string]$Command = 'status',
    [int]$Seconds = 180,
    [switch]$Apply,
    [switch]$DryRun,
    [ValidateSet('total','strict','learn')][string]$Mode,
    [string]$Id,
    [string]$Pattern,
    [string]$Parent = 'svchost.exe',
    [switch]$Window,
    [switch]$Children,
    [switch]$All
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
$Root = 'C:\ProgramData\FlashGuard'; $LogDir = Join-Path $Root 'logs'
$Profile = Join-Path $Root 'profile.json'; $Config = Join-Path $Root 'config.json'
$Journal = Join-Path $Root 'journal.jsonl'; $Kills = Join-Path $Root 'kills.json'
$StateFile = Join-Path $Root 'state.json'; $GuardPs1 = Join-Path $Root 'guard.ps1'
$Beat = Join-Path $Root 'heartbeat'; $TaskName = 'FlashGuard'
$HostGuid = '{B23D10C0-E52E-411E-9D5B-C09FDF709C7D}'
$StartupKey = 'HKCU:\Console\%%Startup'
$WatchNames = @('powershell.exe','pwsh.exe','cmd.exe','sdbinst.exe','wscript.exe','cscript.exe')
$InterParents = @('explorer.exe','WindowsTerminal.exe','wt.exe','OpenConsole.exe','Code.exe','powershell_ise.exe','devenv.exe','sublime_text.exe','notepad++.exe','TotalCMD64.exe')
$Critical = @('dism.exe','sfc.exe','chkdsk.exe','msiexec.exe','winget.exe','robocopy.exe','bcdedit.exe')

trap { Write-Host ("  [!] {0}" -f $_.Exception.Message) -ForegroundColor Red; continue }

$CTX = $false
try {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Text;
public class FgCtx {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct LII { public uint cb; public uint t; }
  [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LII p);
  public static uint Idle() { LII i = new LII(); i.cb = (uint)Marshal.SizeOf(i); GetLastInputInfo(ref i); return (uint)Environment.TickCount - i.t; }
}
'@ -ErrorAction Stop
    $CTX = $true
} catch { $CTX = $false }

$E = [char]27; $VT = $false
try {
    $s = '[DllImport("kernel32.dll")]public static extern IntPtr GetStdHandle(int h);[DllImport("kernel32.dll")]public static extern bool GetConsoleMode(IntPtr h,out uint m);[DllImport("kernel32.dll")]public static extern bool SetConsoleMode(IntPtr h,uint m);'
    $t = Add-Type -MemberDefinition $s -Name V -Namespace FGV -PassThru
    $h = $t::GetStdHandle(-11); $m = 0
    if ($t::GetConsoleMode($h, [ref]$m)) { $VT = $t::SetConsoleMode($h, $m -bor 4) }
} catch { $VT = $false }

function C([int]$r, [int]$g, [int]$b) { if ($VT) { "$E[38;2;$r;$g;$b`m" } else { '' } }
$C = @{ Dim = C 110 118 130; Ok = C 60 220 130; Warn = C 255 190 60; Bad = C 255 90 90; Kill = C 255 70 170; White = C 235 240 245; Grey = C 150 158 170; Acc = C 0 220 255 }
$R = if ($VT) { "$E[0m" } else { '' }

function Bar([int]$P, [int]$W = 22) {
    $f = [int][math]::Round($P / 100 * $W)
    $col = if ($P -ge 70) { $C.Kill } elseif ($P -ge 40) { $C.Warn } else { $C.Ok }
    '{0}{1}{2}{3}{4}' -f $col, ('¦' * $f), $C.Dim, ('¦' * ($W - $f)), $R
}

function Banner {
    Write-Host ''
    Write-Host ('  ¦¦¦¦¦¦¦+¦¦+      ¦¦¦¦¦+ ¦¦¦¦¦¦¦+¦¦+  ¦¦+ ¦¦¦¦¦¦+ ¦¦+   ¦¦+ ¦¦¦¦¦+ ¦¦¦¦¦¦+ ¦¦¦¦¦¦+ ') -ForegroundColor DarkCyan
    Write-Host ('  ¦¦+----+¦¦¦     ¦¦+--¦¦+¦¦+----+¦¦¦  ¦¦¦¦¦+----+ ¦¦¦   ¦¦¦¦¦+--¦¦+¦¦+--¦¦+¦¦+--¦¦+') -ForegroundColor DarkCyan
    Write-Host ('  ¦¦¦¦¦+  ¦¦¦     ¦¦¦¦¦¦¦¦¦¦¦¦¦¦¦+¦¦¦¦¦¦¦¦¦¦¦  ¦¦¦+¦¦¦   ¦¦¦¦¦¦¦¦¦¦¦¦¦¦¦¦¦++¦¦¦  ¦¦¦') -ForegroundColor Cyan
    Write-Host ('  ¦¦+--+  ¦¦¦     ¦¦+--¦¦¦+----¦¦¦¦¦+--¦¦¦¦¦¦   ¦¦¦¦¦¦   ¦¦¦¦¦+--¦¦¦¦¦+--¦¦+¦¦¦  ¦¦¦') -ForegroundColor DarkCyan
    Write-Host ('  ¦¦¦     ¦¦¦¦¦¦¦+¦¦¦  ¦¦¦¦¦¦¦¦¦¦¦¦¦¦  ¦¦¦+¦¦¦¦¦¦+++¦¦¦¦¦¦++¦¦¦  ¦¦¦¦¦¦  ¦¦¦¦¦¦¦¦¦++') -ForegroundColor DarkCyan
    Write-Host ('  +-+     +------++-+  +-++------++-+  +-+ +-----+  +-----+ +-+  +-++-+  +-++-----+ ') -ForegroundColor DarkCyan
    Write-Host ('  v7 "Obsidian" · contesto · reintegro · soppressione all origine') -ForegroundColor DarkGray
    Write-Host ''
}

function Head($T) {
    Write-Host ''
    Write-Host ('  {0}+- {1} {2}{3}' -f $C.Dim, $C.White, $T, $R)
    Write-Host ('  {0}+{1}{2}' -f $C.Dim, ('-' * ([math]::Max(4, 60 - $T.Length))), $R)
}

function Say($M, $Lvl = 'info') {
    $col = switch ($Lvl) { 'ok' { $C.Ok } 'warn' { $C.Warn } 'bad' { $C.Bad } 'kill' { $C.Kill } 'dim' { $C.Dim } default { $C.Grey } }
    $mk = switch ($Lvl) { 'ok' { '?' } 'warn' { '?' } 'bad' { '?' } 'kill' { '?' } default { '·' } }
    Write-Host ('  {0}{1} {2}{3}' -f $col, $mk, $M, $R)
}

function Test-Admin {
    $i = [Security.Principal.WindowsIdentity]::GetCurrent()
    ([Security.Principal.WindowsPrincipal]$i).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Init {
    foreach ($p in @($Root, $LogDir)) { if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }
    if (-not (Test-Path $Profile)) { Set-Content $Profile '{"Signatures":[]}' -Encoding UTF8 }
    if (-not (Test-Path $Kills)) { Set-Content $Kills '{"Records":[]}' -Encoding UTF8 }
    if (-not (Test-Path $Config)) { Set-Content $Config '{"Mode":"total","WarmupSeconds":60,"KillAt":70,"MaxKillsTick":10,"CooldownSeconds":15,"HighConfidence":85,"RelevanceKeep":40,"AutoRestore":true,"IdleSeconds":60}' -Encoding UTF8 }
    if ((Test-Path $Journal) -and (Get-Item $Journal).Length -gt 5MB) { Move-Item $Journal "$Journal.1" -Force -ErrorAction SilentlyContinue }
}

function Get-Conf { try { Get-Content $Config -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Mode='total'; WarmupSeconds=60; KillAt=70; MaxKillsTick=10; CooldownSeconds=15; HighConfidence=85; RelevanceKeep=40; AutoRestore=$true; IdleSeconds=60 } } }
function Save-Conf($c) { $c | ConvertTo-Json | Set-Content $Config -Encoding UTF8 }
function Load-Prof { try { Get-Content $Profile -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Signatures = @() } } }
function Save-Prof($p) { $t = "$Profile.tmp"; $p | ConvertTo-Json -Depth 7 | Set-Content $t -Encoding UTF8; Move-Item $t $Profile -Force }
function Load-Kills { try { Get-Content $Kills -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Records = @() } } }
function Save-Kills($k) { $k | ConvertTo-Json -Depth 6 | Set-Content $Kills -Encoding UTF8 }
function Norm($c) { if (-not $c) { return '' }; (($c -replace '"[^"]*"', 'Q' -replace '\d{2,}', 'N' -replace '\s+', ' ').Trim().ToLower()) }
function Sig($path, $cmd) { $m = [Security.Cryptography.MD5]::Create(); $h = $m.ComputeHash([Text.Encoding]::UTF8.GetBytes(('{0}|{1}' -f $path, (Norm $cmd)))); ([BitConverter]::ToString($h) -replace '-', '').Substring(0, 10).ToLower() }
function Median($a) { if (-not $a -or @($a).Count -eq 0) { return 0 }; $x = @($a) | Sort-Object; $n = $x.Count; if ($n % 2) { $x[[int](($n - 1) / 2)] } else { [int](($x[$n / 2 - 1] + $x[$n / 2]) / 2) } }

function Score($s) {
    if (-not $s) { return 0 }
    $l = @($s.Lives); $med = Median $l; $mad = 0
    if ($l.Count -gt 1) { $mad = Median (@($l | ForEach-Object { [math]::Abs($_ - $med) })) }
    $sc = [math]::Min(55, $s.Count * 9)
    $sc += if ($med -lt 250) { 30 } elseif ($med -lt 600) { 22 } elseif ($med -lt 1200) { 12 } elseif ($med -lt 3000) { 4 } else { 0 }
    if ($mad -lt 350 -and $l.Count -ge 3) { $sc += 12 }
    if ($s.Count -lt 3) { $sc = [math]::Min($sc, 34) }
    if ($med -gt 3000) { $sc = [math]::Min($sc, 18) }
    if ($s.State -eq 'proven') { $sc = [math]::Max($sc, 85) }
    if ($s.State -eq 'vetoed') { $sc = [math]::Min($sc, 15) }
    [math]::Min(100, [math]::Max(0, $sc))
}

function Test-Interactive($P) {
    if (-not $P) { return $false }
    if ($InterParents -contains $P.Name) { return $true }
    try { $x = Get-Process -Id $P.ProcessId -ErrorAction SilentlyContinue; if ($x -and $x.MainWindowHandle -ne 0) { return $true } } catch { }
    return $false
}

function Get-Ctx {
    if (-not $CTX) { return [pscustomobject]@{ Pid = 0; Name = ''; Path = ''; Title = ''; IdleMs = 0; Clip = '' } }
    $fg = 0; $title = ''
    try {
        $hwnd = [FgCtx]::GetForegroundWindow()
        [void][FgCtx]::GetWindowThreadProcessId($hwnd, [ref]$fg)
        $sb = New-Object Text.StringBuilder 512
        [void][FgCtx]::GetWindowText($hwnd, $sb, 512); $title = $sb.ToString()
    } catch { }
    $pr = if ($fg) { Get-CimInstance Win32_Process -Filter "ProcessId=$fg" -ErrorAction SilentlyContinue } else { $null }
    $clip = ''
    try { $clip = "$(Get-Clipboard -Raw)" } catch { }
    [pscustomobject]@{ Pid = $fg; Name = $pr.Name; Path = $pr.ExecutablePath; Title = $title; IdleMs = [int][FgCtx]::Idle(); Clip = $clip }
}

function Get-Relevance {
    param($SpawnerPid, $SpawnerPath, $Cmd, $Ctx)
    $r = 0; $why = @()
    if ($Ctx.Pid -and $SpawnerPid -and $Ctx.Pid -eq $SpawnerPid) { $r += 45; $why += 'generato-da-primo-piano' }
    if ($SpawnerPath -and $Ctx.Path -and $SpawnerPath -eq $Ctx.Path) { $r += 25; $why += 'stesso-programma' }
    $tokens = [regex]::Matches("$Cmd", '[A-Za-z0-9_\-\.]{4,}') | ForEach-Object { $_.Value.ToLower() } | Select-Object -Unique -First 8
    $hay = ('{0} {1}' -f $Ctx.Title, $Ctx.Clip).ToLower()
    $hits = @($tokens | Where-Object { $hay.Contains($_) })
    if ($hits.Count) { $r += [math]::Min(25, $hits.Count * 12); $why += ('riferimenti:' + ($hits -join ',')) }
    if ($Ctx.IdleMs -lt 3000) { $r += 15; $why += 'utente-attivo' }
    elseif ($Ctx.IdleMs -gt 60000) { $r -= 20; $why += 'utente-inattivo' }
    [pscustomobject]@{ Value = [math]::Max(0, [math]::Min(100, $r)); Why = ($why -join ' ') }
}

function Gate {
    param([string]$Name, [string]$Cmd, $Parent, [bool]$HasWindow, [bool]$HasChildren, $Sig, $Conf, $Prof, $Rel)
    if ($Cmd -match 'guard\.ps1|flashguard\.ps1') { return @('KEEP', 'G0', 'se-stesso') }
    if ($Critical -contains $Name) { return @('KEEP', 'G0', 'critico') }
    $sg = @($Prof.Signatures) | Where-Object { $_.Id -eq $Sig } | Select-Object -First 1
    if ($sg -and $sg.State -eq 'vetoed') { return @('KEEP', 'G1', 'protetta') }
    if (Test-Interactive $Parent) { return @('KEEP', 'G2', 'interattivo') }
    if (-not $HasWindow) { return @('KEEP', 'G3', 'senza-finestra') }
    if ($Rel.Value -ge [int]$Conf.RelevanceKeep) { return @('KEEP', 'G4', ('pertinente:' + $Rel.Why)) }
    $sc = Score $sg
    if ($sc -ge [int]$Conf.HighConfidence) { return @('KILL', 'G5', 'confidenza-alta') }
    if ($HasChildren) { return @('KEEP', 'G6', 'ha-figli') }
    if ($Conf.Mode -eq 'total') { return @('KILL', 'G7', ('totale non-pertinente:' + $Rel.Why)) }
    if ($Conf.Mode -eq 'strict' -and $sc -ge [int]$Conf.KillAt) { return @('KILL', 'G7', 'soglia') }
    return @('KEEP', 'G7', 'sotto-soglia')
}

function Restore-Record($r) {
    if (-not $r.Exe -or -not (Test-Path $r.Exe)) { Say ("eseguibile assente: {0}" -f $r.Exe) 'bad'; return $false }
    $args = ''
    if ($r.Cmd) { $args = ($r.Cmd -replace ('^\s*"?' + [regex]::Escape($r.Exe) + '"?\s*'), '') }
    try {
        Start-Process -FilePath $r.Exe -ArgumentList $args -WorkingDirectory $(if ($r.Cwd -and (Test-Path $r.Cwd)) { $r.Cwd } else { Split-Path $r.Exe })
        Say ("reintegrato: {0} {1}" -f $r.Exe, $args) 'ok'
        return $true
    } catch { Say ("reintegro fallito: {0}" -f $_.Exception.Message) 'bad'; return $false }
}

$Engine = @'
$ErrorActionPreference = 'SilentlyContinue'
$root = 'C:\ProgramData\FlashGuard'
$watchNames = @('powershell.exe','pwsh.exe','cmd.exe','sdbinst.exe','wscript.exe','cscript.exe')
$interParents = @('explorer.exe','WindowsTerminal.exe','wt.exe','OpenConsole.exe','Code.exe','powershell_ise.exe','devenv.exe','sublime_text.exe','notepad++.exe','TotalCMD64.exe')
$critical = @('dism.exe','sfc.exe','chkdsk.exe','msiexec.exe','winget.exe','robocopy.exe','bcdedit.exe')
function Norm($c) { if (-not $c) { return '' }; (($c -replace '"[^"]*"','Q' -replace '\d{2,}','N' -replace '\s+',' ').Trim().ToLower()) }
function Sig($p, $c) { $m = [Security.Cryptography.MD5]::Create(); ([BitConverter]::ToString($m.ComputeHash([Text.Encoding]::UTF8.GetBytes("$p|$(Norm $c)"))) -replace '-','').Substring(0,10).ToLower() }
function Load-Prof { try { Get-Content (Join-Path $root 'profile.json') -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Signatures = @() } } }
function Save-Prof($p) { $t = Join-Path $root 'profile.tmp'; $p | ConvertTo-Json -Depth 7 | Set-Content $t -Encoding UTF8; Move-Item $t (Join-Path $root 'profile.json') -Force }
function Load-Kills { try { Get-Content (Join-Path $root 'kills.json') -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Records = @() } } }
function Save-Kills($k) { $k | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $root 'kills.json') -Encoding UTF8 }
function Get-Conf { try { Get-Content (Join-Path $root 'config.json') -Raw | ConvertFrom-Json } catch { [pscustomobject]@{ Mode='total'; WarmupSeconds=60; KillAt=70; MaxKillsTick=10; CooldownSeconds=15; HighConfidence=85; RelevanceKeep=40; AutoRestore=$true; IdleSeconds=60 } } }
function Median($a) { if (-not $a -or @($a).Count -eq 0) { return 0 }; $x = @($a) | Sort-Object; $n = $x.Count; if ($n % 2) { $x[[int](($n-1)/2)] } else { [int](($x[$n/2-1]+$x[$n/2])/2) } }
function Score($s) {
    if (-not $s) { return 0 }
    $l = @($s.Lives); $med = Median $l; $mad = 0
    if ($l.Count -gt 1) { $mad = Median (@($l | ForEach-Object { [math]::Abs($_ - $med) })) }
    $sc = [math]::Min(55, $s.Count * 9)
    $sc += if ($med -lt 250) { 30 } elseif ($med -lt 600) { 22 } elseif ($med -lt 1200) { 12 } elseif ($med -lt 3000) { 4 } else { 0 }
    if ($mad -lt 350 -and $l.Count -ge 3) { $sc += 12 }
    if ($s.Count -lt 3) { $sc = [math]::Min($sc, 34) }
    if ($med -gt 3000) { $sc = [math]::Min($sc, 18) }
    if ($s.State -eq 'proven') { $sc = [math]::Max($sc, 85) }
    if ($s.State -eq 'vetoed') { $sc = [math]::Min($sc, 15) }
    [math]::Min(100, [math]::Max(0, $sc))
}
function Is-Interactive($pp) { if (-not $pp) { return $false }; if ($interParents -contains $pp.Name) { return $true }; $x = Get-Process -Id $pp.ProcessId; if ($x -and $x.MainWindowHandle -ne 0) { return $true }; return $false }
function Has-Window($procId) { [bool](Get-CimInstance Win32_Process -Filter "ParentProcessId=$procId AND (Name='conhost.exe' OR Name='OpenConsole.exe')") }
function Has-Child($procId) { [bool](Get-CimInstance Win32_Process -Filter "ParentProcessId=$procId") }
function Ctx {
    $fg = 0; $title = ''
    try { $h = [FgCtx]::GetForegroundWindow(); [void][FgCtx]::GetWindowThreadProcessId($h, [ref]$fg); $sb = New-Object Text.StringBuilder 512; [void][FgCtx]::GetWindowText($h, $sb, 512); $title = $sb.ToString() } catch { }
    $pr = if ($fg) { Get-CimInstance Win32_Process -Filter "ProcessId=$fg" } else { $null }
    $clip = ''; try { $clip = "$(Get-Clipboard -Raw)" } catch { }
    [pscustomobject]@{ Pid = $fg; Name = $pr.Name; Path = $pr.ExecutablePath; Title = $title; IdleMs = [int][FgCtx]::Idle(); Clip = $clip }
}
function Rel($spawnerPid, $spawnerPath, $cmd, $c) {
    $r = 0; $w = @()
    if ($c.Pid -and $spawnerPid -and $c.Pid -eq $spawnerPid) { $r += 45; $w += 'primo-piano' }
    if ($spawnerPath -and $c.Path -and $spawnerPath -eq $c.Path) { $r += 25; $w += 'stesso-programma' }
    $tk = [regex]::Matches("$cmd", '[A-Za-z0-9_\-\.]{4,}') | ForEach-Object { $_.Value.ToLower() } | Select-Object -Unique -First 8
    $hay = ('{0} {1}' -f $c.Title, $c.Clip).ToLower()
    $h = @($tk | Where-Object { $hay.Contains($_) })
    if ($h.Count) { $r += [math]::Min(25, $h.Count * 12); $w += ('rif:' + ($h -join ',')) }
    if ($c.IdleMs -lt 3000) { $r += 15; $w += 'attivo' } elseif ($c.IdleMs -gt 60000) { $r -= 20; $w += 'inattivo' }
    [pscustomobject]@{ Value = [math]::Max(0, [math]::Min(100, $r)); Why = ($w -join ' ') }
}
'@

$GuardSource = $Engine + @'

$log = Join-Path $root 'logs\guard.log'; $beat = Join-Path $root 'heartbeat'; $jrn = Join-Path $root 'journal.jsonl'
$mutex = New-Object System.Threading.Mutex($false, 'Global\FlashGuard')
if (-not $mutex.WaitOne(0)) { exit 0 }
function GLog($m) { if ((Test-Path $log) -and (Get-Item $log).Length -gt 2MB) { Move-Item $log "$log.1" -Force }; Add-Content $log ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) }
try { Register-CimIndicationEvent -Query 'SELECT * FROM Win32_ProcessStartTrace' -SourceIdentifier G -ErrorAction Stop | Out-Null; GLog 'iscrizione eventi ok' } catch { GLog ('ISCRIZIONE FALLITA: ' + $_.Exception.Message) }
$conf = Get-Conf; $start = Get-Date; $prof = Load-Prof
$pending = @{}; $lastKill = @{}; $dirty = $false; $lastSave = Get-Date
GLog ("v7 · modo={0} · riscaldamento={1}s · pertinenza={2}" -f $conf.Mode, $conf.WarmupSeconds, $conf.RelevanceKeep)
while ($true) {
    Set-Content $beat (Get-Date -Format 's')
    $budget = [int]$conf.MaxKillsTick
    $warm = ((Get-Date) - $start).TotalSeconds -lt [int]$conf.WarmupSeconds
    Get-Event -SourceIdentifier G | ForEach-Object {
        $n = $_.SourceEventArgs.NewEvent
        if ($watchNames -contains $n.ProcessName -and $n.ProcessID -ne $PID) {
            $me = Get-CimInstance Win32_Process -Filter "ProcessId=$($n.ProcessID)"
            if ("$($me.CommandLine)" -notmatch 'guard\.ps1') {
                $sp = Get-CimInstance Win32_Process -Filter "ProcessId=$($n.ParentProcessID)"
                $cmdv = "$($me.CommandLine)"; $pending[$n.ProcessID] = [pscustomobject]@{ T0 = (Get-Date); Id = (Sig "$($sp.ExecutablePath)|$($n.ProcessName)" $cmdv); Name = $n.ProcessName; Cmd = $cmdv; Spawner = "$($sp.ExecutablePath)"; SpawnerName = $sp.Name; Parent = $sp; ParentPid = $me.ParentProcessId; Win = $false; Done = $false }
            }
        }
        Remove-Event -EventIdentifier $_.EventIdentifier
    }
    foreach ($k in @($pending.Keys)) {
        $p = $pending[$k]; if ($p.Done) { continue }
        $age = ((Get-Date) - $p.T0).TotalMilliseconds
        $alive = Get-Process -Id $k -ErrorAction SilentlyContinue
        if (-not $p.Win -and $alive -and $age -ge 40) { if (Has-Window $k) { $p.Win = $true } }
        $go = $false
        if (-not $p.Win -and $age -ge 260) { $go = $true }
        if ($p.Win -and $age -ge 800) { $go = $true }
        if ($age -ge 4000) { $go = $true }
        if (-not $alive -and -not $p.Win) { $go = $true }
        if (-not $go) { continue }

        if ("$($p.Cmd)" -like "<*") { $fresh = (Get-CimInstance Win32_Process -Filter "ProcessId=$k").CommandLine; if ($fresh) { $p.Cmd = $fresh; $p.Id = (Sig "$($p.Spawner)|$($p.Name)" $fresh) } }; $kids = Has-Child $k
        $ctx = Ctx
        $rel = Rel $p.ParentPid $p.Spawner $p.Cmd $ctx
        $v = Gate $p.Name $p.Cmd $p.Parent $p.Win $kids $p.Id $conf $prof $rel
        $sg = @($prof.Signatures) | Where-Object { $_.Id -eq $p.Id } | Select-Object -First 1
        if (-not $sg) { $sg = [pscustomobject]@{ Id = $p.Id; Spawner = $p.Spawner; SpawnerName = $p.SpawnerName; Cmd = $p.Cmd; Count = 0; Lives = @(); State = 'suspect'; LastSeen = (Get-Date).ToString('s') }; $prof.Signatures = @($prof.Signatures) + $sg }
        $sg.Count++; $sg.Lives = @(@($sg.Lives) + [int]$age | Select-Object -Last 20); $sg.LastSeen = (Get-Date).ToString('s')
        $sc = Score $sg
        if ($sg.State -eq 'suspect' -and $sc -ge [int]$conf.KillAt) { $sg.State = 'proven' }
        if ($sg.State -eq 'proven' -and [int]$age -gt 3000 -and $kids) {
            $sg.State = 'vetoed'; GLog "RETROCESSA $($p.Id)"
            if ($conf.AutoRestore) {
                $kr = Load-Kills; $last = @($kr.Records | Where-Object { $_.Sig -eq $p.Id }) | Select-Object -Last 1
                if ($last -and $last.Exe) { try { $a = ($last.Cmd -replace ('^\s*"?' + [regex]::Escape($last.Exe) + '"?\s*'), ''); Start-Process -FilePath $last.Exe -ArgumentList $a -WorkingDirectory (Split-Path $last.Exe); GLog "REINTEGRO auto $($last.Exe)" } catch { } }
            }
        }
        $cold = $false
        if ($lastKill.ContainsKey($p.Id)) { $cold = ((Get-Date) - $lastKill[$p.Id]).TotalSeconds -lt [int]$conf.CooldownSeconds }
        if ($v[0] -eq 'KILL' -and -not $warm -and -not $cold -and $budget -gt 0) {
            $exe = (Get-CimInstance Win32_Process -Filter "ProcessId=$k").ExecutablePath
            $kr = Load-Kills
            $kr.Records = @(@($kr.Records) + [pscustomobject]@{ T = (Get-Date).ToString('s'); Name = $p.Name; Cmd = $p.Cmd; Exe = $exe; Cwd = (Split-Path "$exe"); Sig = $p.Id; Gate = $v[1]; Why = $v[2]; Rel = $rel.Value } | Select-Object -Last 200)
            Save-Kills $kr
            GLog ("KILL {0} {1} {2} score={3} rel={4}" -f $p.Name, $v[1], $v[2], $sc, $rel.Value)
            Stop-Process -Id $k -Force
            $lastKill[$p.Id] = Get-Date; $budget--
        } elseif ($warm) { GLog ("PROVA {0} {1} {2} rel={3}" -f $p.Name, $v[1], $v[2], $rel.Value) }
        try { (@{ t = (Get-Date).ToString('s'); id = $p.Id; name = $p.Name; ms = [int]$age; win = $p.Win; kids = $kids; score = $sc; rel = $rel.Value; gate = $v[1]; why = $v[2]; act = $v[0]; cmd = $p.Cmd } | ConvertTo-Json -Compress) | Add-Content $jrn } catch { }
        $p.Done = $true; $pending.Remove($k); $dirty = $true
    }
    if ($dirty -and ((Get-Date) - $lastSave).TotalSeconds -ge 3) { Save-Prof $prof; $dirty = $false; $lastSave = Get-Date }
    Start-Sleep -Milliseconds 60
}
'@

function Show-Report {
    Head 'PROFILO'
    $conf = Get-Conf
    Say ("modo {0} · pertinenza {1} · confidenza {2}" -f $conf.Mode, $conf.RelevanceKeep, $conf.HighConfidence) 'dim'
    $p = Load-Prof
    $sigs = @($p.Signatures) | Sort-Object @{ e = { -(Score $_) } }
    if (-not $sigs.Count) { Say 'Nessuna firma. Esegui discover.' 'warn'; return }
    foreach ($s in $sigs) {
        $sc = Score $s
        $st = switch ($s.State) { 'proven' { $C.Kill + 'ABBATTUTA' } 'vetoed' { $C.Ok + 'PROTETTA' } default { $C.Warn + 'IN STUDIO' } }
        Write-Host ('  {0,4}  {1}{2,-11}{3} {4,5}x {5,7}ms {6}{7}{8}' -f $sc, $st, '', $R, $s.Count, (Median @($s.Lives)), $C.Grey, $s.SpawnerName, $R)
        Write-Host ('        {0}{1}' -f (Bar $sc), $R)
        Write-Host ('        {0}{1}{2}' -f $C.Dim, $s.Cmd, $R)
        Write-Host ('        {0}id {1}{2}' -f $C.Dim, $s.Id, $R)
    }
}

function Invoke-Discover {
    Head ("SCOPERTA · {0}s" -f $Seconds)
    $prof = Load-Prof; $wins = @{}; $seen = 0
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        foreach ($w in (Get-Process conhost, OpenConsole -ErrorAction SilentlyContinue)) {
            if (-not $wins.ContainsKey($w.Id)) {
                $a = Get-CimInstance Win32_Process -Filter "ProcessId=$($w.Id)" -ErrorAction SilentlyContinue
                $app = Get-CimInstance Win32_Process -Filter "ProcessId=$($a.ParentProcessId)" -ErrorAction SilentlyContinue
                $sp = Get-CimInstance Win32_Process -Filter "ProcessId=$($app.ParentProcessId)" -ErrorAction SilentlyContinue
                if ($app) { $wins[$w.Id] = [pscustomobject]@{ T0 = (Get-Date); Id = (Sig "$($sp.ExecutablePath)" "$($app.CommandLine)"); App = $app.Name; Spawner = $sp.Name; Path = $sp.ExecutablePath; Cmd = "$($app.CommandLine)"; Inter = (Test-Interactive $sp) } }
            }
        }
        foreach ($g in @($wins.Keys | Where-Object { -not (Get-Process -Id $_ -ErrorAction SilentlyContinue) })) {
            $x = $wins[$g]; $life = [int]((Get-Date) - $x.T0).TotalMilliseconds
            $s = @($prof.Signatures) | Where-Object { $_.Id -eq $x.Id } | Select-Object -First 1
            if (-not $s) { $s = [pscustomobject]@{ Id = $x.Id; Spawner = $x.Path; SpawnerName = $x.Spawner; Cmd = $x.Cmd; Count = 0; Lives = @(); State = 'suspect'; LastSeen = (Get-Date).ToString('s') }; $prof.Signatures = @($prof.Signatures) + $s }
            $s.Count++; $s.Lives = @(@($s.Lives) + $life | Select-Object -Last 20); $s.LastSeen = (Get-Date).ToString('s')
            $sc = Score $s
            if ($s.State -eq 'suspect' -and $sc -ge 70) { $s.State = 'proven' }
            Say ('{0,5}ms {1,-15} score {2,3} {3}' -f $life, $x.App, $sc, $(if ($x.Inter) { '(interattivo)' } else { '' })) $(if ($sc -ge 70) { 'kill' } elseif ($sc -ge 40) { 'warn' } else { 'dim' })
            $wins.Remove($g); $seen++
        }
        Start-Sleep -Milliseconds 100
    }
    Save-Prof $prof; Say ("aggiornato · {0} finestre" -f $seen) 'ok'; Show-Report
}

function Invoke-Live {
    Head ("DASHBOARD · {0}" -f $(if ($Apply) { 'APPLICA' } else { 'solo lettura' }))
    $prof = Load-Prof; $conf = Get-Conf
    $feed = New-Object System.Collections.ArrayList; $seen = 0; $killed = 0
    Register-CimIndicationEvent -Query 'SELECT * FROM Win32_ProcessStartTrace' -SourceIdentifier L | Out-Null
    while ($true) {
        Get-Event -SourceIdentifier L -ErrorAction SilentlyContinue | ForEach-Object {
            $n = $_.SourceEventArgs.NewEvent
            if ($WatchNames -contains $n.ProcessName -and $n.ProcessID -ne $PID) {
                $me = Get-CimInstance Win32_Process -Filter "ProcessId=$($n.ProcessID)"
                $sp = Get-CimInstance Win32_Process -Filter "ProcessId=$($n.ParentProcessID)"
                $id = Sig "$($sp.ExecutablePath)" "$($me.CommandLine)"
                $sg = @($prof.Signatures) | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                $sc = Score $sg; $inter = Test-Interactive $sp
                $rel = Get-Relevance $me.ParentProcessId "$($sp.ExecutablePath)" "$($me.CommandLine)" (Get-Ctx)
                $seen++
                $dead = $false
                if ($Apply -and -not $inter -and $rel.Value -lt [int]$conf.RelevanceKeep -and ($conf.Mode -eq 'total' -or $sc -ge [int]$conf.KillAt)) { Stop-Process -Id $n.ProcessID -Force -ErrorAction SilentlyContinue; $killed++; $dead = $true }
                [void]$feed.Add([pscustomobject]@{ T = (Get-Date -Format 'HH:mm:ss'); S = $sc; Rl = $rel.Value; D = $dead; I = $inter; C = "$($me.CommandLine)"; W = $rel.Why })
                if ($feed.Count -gt 8) { $feed.RemoveAt(0) }
            }
            Remove-Event -EventIdentifier $_.EventIdentifier
        }
        if ($VT) { Write-Host "$E[2J$E[H" -NoNewline }
        Write-Host ('  {0}modo {1} · avvii {2} · abbattuti {3}{4}              ' -f $C.White, $conf.Mode, $seen, $killed, $R)
        Write-Host ('  {0}{1}{2}' -f $C.Dim, ('-' * 58), $R)
        foreach ($f in $feed) {
            $col = if ($f.D) { $C.Kill } elseif ($f.I -or $f.Rl -ge 40) { $C.Ok } else { $C.Grey }
            Write-Host ('  {0}{1} sc{2,3} rel{3,3} {4}{5}' -f $col, $f.T, $f.S, $f.Rl, $(if ($f.D) { '?' } else { ' ' }), $R)
            Write-Host ('     {0}{1}{2}          ' -f $C.Dim, $f.C, $R)
        }
        Start-Sleep -Milliseconds 70
    }
}

function Invoke-Arm {
    Head 'ARMO'
    $conf = Get-Conf
    Say ("modo {0} · riscaldamento {1}s · reintegro auto {2}" -f $conf.Mode, $conf.WarmupSeconds, $conf.AutoRestore) 'ok'
    if ($DryRun) { Say 'Prova: nessuna modifica.' 'warn'; return }
    $state = [pscustomobject]@{ Installed = (Get-Date).ToString('s'); DelegationConsole = (Get-ItemProperty $StartupKey -EA 0).DelegationConsole; DelegationTerminal = (Get-ItemProperty $StartupKey -EA 0).DelegationTerminal; Suppressed = @() }
    New-Item $StartupKey -Force | Out-Null
    Set-ItemProperty $StartupKey -Name DelegationConsole -Value $HostGuid
    Set-ItemProperty $StartupKey -Name DelegationTerminal -Value $HostGuid
    $state | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
    Set-Content $GuardPs1 $GuardSource -Encoding UTF8; Unblock-File $GuardPs1 -EA 0
    $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $GuardPs1)
    $t = New-ScheduledTaskTrigger -AtLogOn
    $t.Repetition = (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 2) -RepetitionDuration ((New-TimeSpan -Days 3650))).Repetition
    $st = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $a -Trigger $t -Settings $st -RunLevel Highest -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName -EA 0
    Say 'Armato. Riscaldamento in corso.' 'ok'
}

function Invoke-Disarm {
    Head 'DISARMO'
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -EA 0
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA 0 | Where-Object { $_.CommandLine -match 'guard\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -EA 0 }
    if (Test-Path $StateFile) {
        $s = Get-Content $StateFile -Raw | ConvertFrom-Json
        Set-ItemProperty $StartupKey -Name DelegationConsole -Value $(if ($s.DelegationConsole) { $s.DelegationConsole } else { '{00000000-0000-0000-0000-000000000000}' })
        Set-ItemProperty $StartupKey -Name DelegationTerminal -Value $(if ($s.DelegationTerminal) { $s.DelegationTerminal } else { '{00000000-0000-0000-0000-000000000000}' })
    }
    Say 'Disarmato.' 'ok'
}

function Invoke-Suppress {
    Head 'SOPPRESSIONE ALL ORIGINE'
    $p = Load-Prof
    $targets = @($p.Signatures | Where-Object { (Score $_) -ge 70 } | ForEach-Object { Norm $_.Cmd })
    if (-not $targets.Count) { Say 'Nessuna firma sopra soglia.' 'warn'; return }
    $hit = @()
    foreach ($t in (Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        foreach ($act in $t.Actions) {
            $line = Norm ("{0} {1}" -f $act.Execute, $act.Arguments)
            foreach ($tg in $targets) { if ($line -like "*$tg*" -or $tg -like "*$line*") { $hit += [pscustomobject]@{ Path = $t.TaskPath; Name = $t.TaskName; Action = $line } } }
        }
    }
    $hit = @($hit | Sort-Object Name -Unique)
    if (-not $hit.Count) { Say 'Nessun task corrisponde.' 'dim'; return }
    $state = if (Test-Path $StateFile) { Get-Content $StateFile -Raw | ConvertFrom-Json } else { [pscustomobject]@{ Installed = (Get-Date).ToString('s'); DelegationConsole = $null; DelegationTerminal = $null; Suppressed = @() } }
    foreach ($x in $hit) {
        Say ("{0}{1} -> {2}" -f $x.Path, $x.Name, $x.Action) 'warn'
        if (-not $DryRun) {
            try { Disable-ScheduledTask -TaskPath $x.Path -TaskName $x.Name -ErrorAction Stop | Out-Null; $state.Suppressed = @(@($state.Suppressed) + [pscustomobject]@{ Path = $x.Path; Name = $x.Name }); Say '  disattivato' 'ok' }
            catch { Say ("  errore: {0}" -f $_.Exception.Message) 'bad' }
        }
    }
    if (-not $DryRun) { $state | ConvertTo-Json -Depth 6 | Set-Content $StateFile -Encoding UTF8 }
}

function Invoke-Unsuppress {
    Head 'RIPRISTINO TASK'
    if (-not (Test-Path $StateFile)) { Say 'Nessuno stato.' 'warn'; return }
    $s = Get-Content $StateFile -Raw | ConvertFrom-Json
    foreach ($x in @($s.Suppressed)) { Enable-ScheduledTask -TaskPath $x.Path -TaskName $x.Name -EA 0 | Out-Null; Say ("riattivato {0}{1}" -f $x.Path, $x.Name) 'ok' }
    $s.Suppressed = @(); $s | ConvertTo-Json -Depth 6 | Set-Content $StateFile -Encoding UTF8
}

function Invoke-Restore {
    Head 'REINTEGRO'
    $k = Load-Kills
    $recs = if ($All) { @($k.Records) } elseif ($Id) { @($k.Records | Where-Object { $_.Sig -eq $Id }) } else { @($k.Records) | Select-Object -Last 1 }
    if (-not $recs.Count) { Say 'Nessuna uccisione registrata.' 'dim'; return }
    foreach ($r in $recs) {
        Say ("{0} · {1} · {2}" -f $r.T, $r.Gate, $r.Cmd) 'dim'
        if (-not $DryRun) { if (Restore-Record $r) { $p = Load-Prof; $s = @($p.Signatures) | Where-Object { $_.Id -eq $r.Sig } | Select-Object -First 1; if ($s) { $s.State = 'vetoed'; Save-Prof $p } } }
    }
}

function Invoke-Undo {
    Head 'ANNULLA ULTIMA'
    $k = Load-Kills
    $r = @($k.Records) | Select-Object -Last 1
    if (-not $r) { Say 'Niente da annullare.' 'dim'; return }
    Say ("{0} · {1}" -f $r.T, $r.Cmd) 'dim'
    if (-not $DryRun) { if (Restore-Record $r) { $p = Load-Prof; $s = @($p.Signatures) | Where-Object { $_.Id -eq $r.Sig } | Select-Object -First 1; if ($s) { $s.State = 'vetoed'; Save-Prof $p }; Say 'firma protetta.' 'ok' } }
}

function Invoke-Mode {
    Head 'MODO'
    $conf = Get-Conf
    if (-not $Mode) { Say ("attuale: {0}" -f $conf.Mode) 'dim'; return }
    $conf.Mode = $Mode; Save-Conf $conf; Say ("impostato: {0}" -f $Mode) 'ok'
}

function Invoke-Promote {
    $p = Load-Prof; $s = @($p.Signatures) | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $s) { Say 'Firma inesistente.' 'bad'; return }
    $s.State = 'proven'; Save-Prof $p; Say ("Promossa {0}" -f $Id) 'ok'
}

function Invoke-Veto {
    $p = Load-Prof; $s = @($p.Signatures) | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $s) { Say 'Firma inesistente.' 'bad'; return }
    $s.State = 'vetoed'; Save-Prof $p; Say ("Protetta {0}" -f $Id) 'ok'
}

function Invoke-Prune {
    $p = Load-Prof; $lim = (Get-Date).AddDays(-14); $b = @($p.Signatures).Count
    $p.Signatures = @($p.Signatures | Where-Object { $_.State -eq 'proven' -or ([datetime]$_.LastSeen) -gt $lim })
    Save-Prof $p; Say ("Rimosse {0}" -f ($b - @($p.Signatures).Count)) 'ok'
}

function Invoke-Explain {
    Head 'SPIEGAZIONE'
    if (-not $Pattern) { Say 'Uso: explain -Pattern "riga"' 'warn'; return }
    $ctx = Get-Ctx
    $rel = Get-Relevance 0 '' $Pattern $ctx
    Say ("contesto: {0} · titolo: {1}" -f $ctx.Name, $ctx.Title) 'dim'
    Say ("pertinenza: {0} · {1}" -f $rel.Value, $rel.Why) 'dim'
    foreach ($s in @((Load-Prof).Signatures)) { if ((Norm $s.Cmd) -eq (Norm $Pattern)) { Write-Host ('  {0}{1}' -f (Bar (Score $s)), $R); Say ('{0} · score {1}' -f $s.State, (Score $s)) 'kill' } }
}

function Invoke-Simulate {
    Head 'SIMULAZIONE'
    if (-not $Pattern) { Say 'Uso: simulate -Pattern "riga" [-Window] [-Children] [-Parent x]' 'warn'; return }
    $conf = Get-Conf; $prof = Load-Prof
    $rel = [pscustomobject]@{ Value = 0; Why = 'simulato' }
    $fake = [pscustomobject]@{ Name = $Parent; ProcessId = 0 }
    $v = Gate 'cmd.exe' $Pattern $fake ([bool]$Window) ([bool]$Children) 'simulato' $conf $prof $rel
    Say ("{0} · {1} · {2}" -f $v[0], $v[1], $v[2]) $(if ($v[0] -eq 'KILL') { 'kill' } else { 'ok' })
}

function Invoke-Selftest {
    Head 'AUTODIAGNOSI'
    $conf = Get-Conf; $prof = [pscustomobject]@{ Signatures = @() }
    $z = [pscustomobject]@{ Value = 0; Why = '' }
    $hi = [pscustomobject]@{ Value = 80; Why = 'contesto' }
    $cases = @(
        @{ n = 'cmd'; c = 'cmd /c echo'; p = 'svchost.exe'; w = $true; k = $false; r = $z; e = 'KILL' }
        @{ n = 'cmd'; c = 'cmd /c echo'; p = 'svchost.exe'; w = $false; k = $false; r = $z; e = 'KEEP' }
        @{ n = 'cmd'; c = 'cmd /c echo'; p = 'explorer.exe'; w = $true; k = $false; r = $z; e = 'KEEP' }
        @{ n = 'cmd'; c = 'cmd /c build.bat'; p = 'svchost.exe'; w = $true; k = $true; r = $z; e = 'KEEP' }
        @{ n = 'cmd'; c = 'cmd /c build.bat'; p = 'svchost.exe'; w = $true; k = $false; r = $hi; e = 'KEEP' }
        @{ n = 'dism.exe'; c = 'dism /online'; p = 'svchost.exe'; w = $true; k = $false; r = $z; e = 'KEEP' }
        @{ n = 'powershell.exe'; c = 'powershell -File guard.ps1'; p = 'svchost.exe'; w = $true; k = $false; r = $z; e = 'KEEP' }
    )
    $fail = 0
    foreach ($x in $cases) {
        $fake = [pscustomobject]@{ Name = $x.p; ProcessId = 0 }
        $v = Gate $x.n $x.c $fake $x.w $x.k 'x' $conf $prof $x.r
        $good = $v[0] -eq $x.e
        if (-not $good) { $fail++ }
        Say ('{0} {1,-16} finestra={2} figli={3} pertinenza={4} -> {5}' -f $(if ($good) { '?' } else { '?' }), $x.n, $x.w, $x.k, $x.r.Value, $v[0]) $(if ($good) { 'ok' } else { 'bad' })
    }
    Say ("falliti: {0}" -f $fail) $(if ($fail) { 'bad' } else { 'ok' })
}

function Invoke-Doctor {
    Head 'DIAGNOSTICA'
    $conf = Get-Conf
    Say ("amministratore {0} · contesto {1} · modo {2}" -f (Test-Admin), $CTX, $conf.Mode) 'dim'
    if (Test-Path $Beat) { $a = ((Get-Date) - (Get-Item $Beat).LastWriteTime).TotalSeconds; Say ("heartbeat {0:N0}s" -f $a) $(if ($a -lt 30) { 'ok' } else { 'warn' }) }
    Say ("uccisioni registrate: {0}" -f @((Load-Kills).Records).Count) 'dim'
}

function Invoke-Export {
    $out = Join-Path $LogDir ('report_{0}.txt' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    (Load-Prof).Signatures | ForEach-Object { '{0} | {1} | score {2} | {3} | {4}' -f $_.Id, $_.State, (Score $_), $_.SpawnerName, $_.Cmd } | Set-Content $out -Encoding UTF8
    Say ("Esportato: {0}" -f $out) 'ok'
}

function Invoke-Status {
    Head 'STATO'
    $conf = Get-Conf; $p = Load-Prof
    $t = Get-ScheduledTask -TaskName $TaskName -EA 0
    $g = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA 0 | Where-Object { $_.CommandLine -match 'guard\.ps1' })
    Say ("modo {0} · guardiano {1} · processo {2} · contesto {3}" -f $conf.Mode, $(if ($t) { $t.State } else { 'non armato' }), $(if ($g.Count) { 'attivo' } else { 'spento' }), $CTX) 'dim'
}

Clear-Host
Banner
Init
if (-not (Test-Admin) -and $Command -notin 'status','report','explain','doctor','mode','simulate','selftest' -and $Command -ne 'live' -and $Command -ne 'live') {
    Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $PSCommandPath),$Command)
    exit 0
}
switch ($Command) {
    'report' { Show-Report } 'discover' { Invoke-Discover } 'live' { Invoke-Live }
    'arm' { Invoke-Arm } 'disarm' { Invoke-Disarm } 'mode' { Invoke-Mode }
    'suppress' { Invoke-Suppress } 'unsuppress' { Invoke-Unsuppress }
    'restore' { Invoke-Restore } 'undo' { Invoke-Undo }
    'promote' { Invoke-Promote } 'veto' { Invoke-Veto } 'prune' { Invoke-Prune }
    'explain' { Invoke-Explain } 'simulate' { Invoke-Simulate } 'selftest' { Invoke-Selftest }
    'doctor' { Invoke-Doctor } 'export' { Invoke-Export } 'status' { Invoke-Status }
}
Write-Host ''








