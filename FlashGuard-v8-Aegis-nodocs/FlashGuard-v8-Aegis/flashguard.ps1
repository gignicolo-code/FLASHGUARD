#Requires -Version 5.1
<#
.SYNOPSIS
    FlashGuard v8 "Aegis" - Single-source Win32 console-flash suppressor & root-cause hunter.
.NOTES
    Runtime: Windows PowerShell 5.1 + .NET Framework 4.x (C# 5.0 embedded engine).
    Data dir: C:\ProgramData\FlashGuard
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('daemon', 'install', 'uninstall', 'arm', 'disarm', 'mode', 'suppress', 'restore', 'status', 'dashboard', 'report', 'rootcause', 'diag', 'selftest')]
    [string]$Action = 'status',

    [Parameter()]
    [string]$Value = '',

    [Parameter()]
    [string]$Target = '',

    [Parameter()]
    [switch]$Quarantine,

    [Parameter()]
    [switch]$RemoveData
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ===========================================================================
# Constants & Portable Paths
# ===========================================================================
$script:FGVersion      = '8.0.0-aegis'
$script:TaskName       = 'FlashGuard-Aegis'
$script:LegacyTasks    = @('FlashGuard', 'FlashGuard-v7', 'FlashGuardDaemon', 'FlashGuard Monitor')
$script:BaseDir        = Join-Path $env:ProgramData 'FlashGuard'
$script:ConfigPath     = Join-Path $script:BaseDir 'config.json'
$script:ExampleConfig  = Join-Path $PSScriptRoot 'config.example.json'
$script:StateDir       = Join-Path $script:BaseDir 'state'
$script:LogDir         = Join-Path $script:BaseDir 'logs'
$script:CacheDir       = Join-Path $script:BaseDir 'cache'
$script:QuarantineDir  = Join-Path $script:BaseDir 'quarantine'
$script:ControlPath    = Join-Path $script:StateDir 'control.json'
$script:StatusPath     = Join-Path $script:StateDir 'status.json'
$script:LastActionPath = Join-Path $script:StateDir 'last-action.json'
$script:EventsLogPath  = Join-Path $script:LogDir 'events.jsonl'
$script:ErrorLogPath   = Join-Path $script:LogDir 'errors.log'
$script:SigCachePath   = Join-Path $script:CacheDir 'sig-cache.json'
$script:InstalledPs1   = Join-Path $script:BaseDir 'flashguard.ps1'
$script:MutexName      = 'Local\FlashGuard_v8_Aegis_Daemon'

$script:ValidModes = @('cloak', 'total', 'strict', 'learn')

$script:CriticalProcesses = @(
    'system', 'idle', 'smss', 'csrss', 'wininit', 'winlogon', 'services', 'lsass',
    'svchost', 'explorer', 'dwm', 'sihost', 'taskmgr', 'fontdrvhost', 'audiodg',
    'runtimebroker', 'searchhost', 'startmenuexperiencehost', 'shellexperiencehost',
    'ctfmon', 'spoolsv', 'securityhealthservice', 'msmpeng', 'tiworker', 'trustedinstaller',
    'windowsterminal', 'openconsole'
)

$script:TargetConsoleProcesses = @(
    'cmd', 'powershell', 'pwsh', 'wscript', 'cscript', 'mshta', 'conhost'
)

$script:SafeParentProcesses = @(
    'explorer', 'windowsterminal', 'wt', 'code', 'devenv', 'pycharm64', 'idea64',
    'rider64', 'clion64', 'webstorm64', 'goland64', 'cursor', 'powershell_ise'
)

# ===========================================================================
# Utility Helpers (StrictMode-safe)
# ===========================================================================
function Get-PropValue {
    param(
        $Object,
        [string]$Name,
        $Default = $null
    )
    if ($null -eq $Object) { return $Default }
    $propNames = @($Object.PSObject.Properties | ForEach-Object { $_.Name })
    if ($propNames -contains $Name) {
        return $Object.$Name
    }
    return $Default
}

function Ensure-Directories {
    foreach ($dir in @($script:BaseDir, $script:StateDir, $script:LogDir, $script:CacheDir, $script:QuarantineDir)) {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }
}

function Write-AtomicJson {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Data
    )
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $tmp = '{0}.{1}.tmp' -f $Path, ([Guid]::NewGuid().ToString('N'))
    $json = $Data | ConvertTo-Json -Depth 10
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmp, $json, $utf8NoBom)
    if (Test-Path -LiteralPath $Path) {
        [System.IO.File]::Replace($tmp, $Path, $null, $true)
    } else {
        [System.IO.File]::Move($tmp, $Path)
    }
}

function Read-JsonSafe {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return $null
        }
        return ($raw | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-ErrorLog {
    param([string]$Message)
    try {
        Ensure-Directories
        $line = '[{0}] {1}' -f ([DateTime]::UtcNow.ToString('o')), $Message
        Add-Content -LiteralPath $script:ErrorLogPath -Value $line -Encoding UTF8
    } catch {
        # Best effort only
    }
}

function Append-EventLog {
    param([System.Collections.IDictionary]$EventObj)
    try {
        Ensure-Directories
        $line = $EventObj | ConvertTo-Json -Compress -Depth 6
        Add-Content -LiteralPath $script:EventsLogPath -Value $line -Encoding UTF8
        $fi = New-Object System.IO.FileInfo($script:EventsLogPath)
        if ($fi.Exists -and $fi.Length -gt 5242880) {
            $bak = '{0}.bak' -f $script:EventsLogPath
            if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force }
            Move-Item -LiteralPath $script:EventsLogPath -Destination $bak -Force
        }
    } catch {
        Write-ErrorLog ('Append-EventLog failed: ' + $_.Exception.Message)
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DefaultConfig {
    return [ordered]@{
        Mode               = 'cloak'
        KillAt             = 85
        HighConfidence     = 65
        CloakAt            = 40
        WarmupSeconds      = 15
        CooldownSeconds    = 30
        ReadClipboard      = $false
        PreCloakEnabled    = $true
        MaxTreeDepth       = 8
        DashboardRefreshMs = 1000
        AllowProcessNames  = @('windowsterminal', 'code', 'devenv', 'explorer', 'openconsole')
        AllowPaths         = @()
        SuppressRules      = @()
        TrustedPublishers  = @('Microsoft Corporation', 'Microsoft Windows', 'Microsoft Windows Publisher')
    }
}

function ConvertTo-NormalizedConfig {
    param($RawObj)
    $def = Get-DefaultConfig
    $cfg = [ordered]@{}
    $propNames = if ($null -ne $RawObj) { @($RawObj.PSObject.Properties | ForEach-Object { $_.Name }) } else { @() }
    foreach ($k in $def.Keys) {
        $val = $def[$k]
        if ($propNames -contains $k) {
            $candidate = $RawObj.$k
            if ($null -ne $candidate) {
                $val = $candidate
            }
        }
        $cfg[$k] = $val
    }
    $m = ([string]$cfg['Mode']).ToLowerInvariant()
    if ($script:ValidModes -notcontains $m) {
        $cfg['Mode'] = 'cloak'
    } else {
        $cfg['Mode'] = $m
    }
    $cfg['KillAt'] = [Math]::Max(50, [Math]::Min(100, [int]$cfg['KillAt']))
    $cfg['HighConfidence'] = [Math]::Max(30, [Math]::Min(100, [int]$cfg['HighConfidence']))
    $cfg['CloakAt'] = [Math]::Max(10, [Math]::Min(100, [int]$cfg['CloakAt']))
    $cfg['WarmupSeconds'] = [Math]::Max(0, [Math]::Min(300, [int]$cfg['WarmupSeconds']))
    $cfg['CooldownSeconds'] = [Math]::Max(1, [Math]::Min(600, [int]$cfg['CooldownSeconds']))
    $cfg['MaxTreeDepth'] = [Math]::Max(1, [Math]::Min(8, [int]$cfg['MaxTreeDepth']))
    $cfg['DashboardRefreshMs'] = [Math]::Max(250, [Math]::Min(5000, [int]$cfg['DashboardRefreshMs']))
    $cfg['ReadClipboard'] = [bool]$cfg['ReadClipboard']
    $cfg['PreCloakEnabled'] = [bool]$cfg['PreCloakEnabled']
    $cfg['AllowProcessNames'] = @($cfg['AllowProcessNames'] | ForEach-Object { ([string]$_).ToLowerInvariant().Replace('.exe', '') } | Where-Object { $_ })
    $cfg['AllowPaths'] = @($cfg['AllowPaths'] | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    $cfg['SuppressRules'] = @($cfg['SuppressRules'] | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
    $cfg['TrustedPublishers'] = @($cfg['TrustedPublishers'] | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    return [PSCustomObject]$cfg
}

function Load-Config {
    if (Test-Path -LiteralPath $script:ConfigPath) {
        $parsed = Read-JsonSafe -Path $script:ConfigPath
        if ($null -ne $parsed) {
            return (ConvertTo-NormalizedConfig -RawObj $parsed)
        }
        Write-ErrorLog 'config.json invalid; falling back to defaults.'
    } elseif (Test-Path -LiteralPath $script:ExampleConfig) {
        $parsedEx = Read-JsonSafe -Path $script:ExampleConfig
        if ($null -ne $parsedEx) {
            return (ConvertTo-NormalizedConfig -RawObj $parsedEx)
        }
    }
    return (ConvertTo-NormalizedConfig -RawObj $null)
}

function Get-ControlState {
    $raw = Read-JsonSafe -Path $script:ControlPath
    if ($null -ne $raw) {
        return [PSCustomObject]@{
            Armed     = [bool](Get-PropValue -Object $raw -Name 'Armed' -Default $true)
            UpdatedAt = [string](Get-PropValue -Object $raw -Name 'UpdatedAt' -Default ([DateTime]::UtcNow.ToString('o')))
        }
    }
    return [PSCustomObject]@{
        Armed     = $true
        UpdatedAt = [DateTime]::UtcNow.ToString('o')
    }
}

function Set-ControlState {
    param([bool]$Armed)
    Ensure-Directories
    $obj = [ordered]@{
        Armed     = $Armed
        UpdatedAt = [DateTime]::UtcNow.ToString('o')
    }
    Write-AtomicJson -Path $script:ControlPath -Data $obj
}

# ===========================================================================
# Embedded C# 5.0 Native Win32 Engine (no WMI, Toolhelp32 + SetWinEventHook)
# ===========================================================================
$script:AegisCSharp = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace FlashGuardAegis
{
    public sealed class HookEvent
    {
        public IntPtr Hwnd { get; set; }
        public uint Pid { get; set; }
        public uint EventType { get; set; }
        public string ClassName { get; set; }
        public string WindowTitle { get; set; }
        public bool PreCloaked { get; set; }
        public string TimestampUtc { get; set; }
    }

    public sealed class ProcNode
    {
        public uint Pid { get; set; }
        public uint ParentPid { get; set; }
        public string Name { get; set; }
        public string ImagePath { get; set; }
        public int Depth { get; set; }
    }

    public static class NativeEngine
    {
        private const uint EVENT_OBJECT_CREATE = 0x8000;
        private const uint EVENT_OBJECT_SHOW   = 0x8002;
        private const uint WINEVENT_OUTOFCONTEXT   = 0x0000;
        private const uint WINEVENT_SKIPOWNPROCESS = 0x0002;
        private const uint WM_QUIT = 0x0012;
        private const int  SW_HIDE = 0;
        private const int  SW_SHOW = 5;
        private const uint TH32CS_SNAPPROCESS = 0x00000002;
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        private const uint PROCESS_TERMINATE = 0x0001;
        private static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT
        {
            public int X;
            public int Y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSG
        {
            public IntPtr hwnd;
            public uint message;
            public IntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public POINT pt;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32W
        {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        private delegate void WinEventDelegate(
            IntPtr hWinEventHook,
            uint eventType,
            IntPtr hwnd,
            int idObject,
            int idChild,
            uint dwEventThread,
            uint dwmsEventTime);

        [DllImport("user32.dll")]
        private static extern IntPtr SetWinEventHook(
            uint eventMin, uint eventMax, IntPtr hmodWinEventProc,
            WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);

        [DllImport("user32.dll")]
        private static extern bool UnhookWinEvent(IntPtr hWinEventHook);

        [DllImport("user32.dll")]
        private static extern int GetMessage(out MSG lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

        [DllImport("user32.dll")]
        private static extern bool TranslateMessage(ref MSG lpMsg);

        [DllImport("user32.dll")]
        private static extern IntPtr DispatchMessage(ref MSG lpMsg);

        [DllImport("user32.dll")]
        private static extern bool PostThreadMessage(uint idThread, uint Msg, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentProcessId();

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

        [DllImport("kernel32.dll", EntryPoint = "Process32FirstW", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32FirstW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", EntryPoint = "Process32NextW", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32NextW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);

        [DllImport("kernel32.dll", EntryPoint = "QueryFullProcessImageNameW", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName, ref uint lpdwSize);

        private static readonly ConcurrentQueue<HookEvent> _queue = new ConcurrentQueue<HookEvent>();
        private static readonly HashSet<string> _targetNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly HashSet<string> _safeParents = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly HashSet<string> _allowNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly object _cfgLock = new object();

        private static volatile bool _armed = true;
        private static volatile bool _preCloak = true;
        private static volatile bool _running = false;
        private static volatile uint _hookThreadId = 0;
        private static Thread _hookThread = null;
        private static WinEventDelegate _delegateRef = null;
        private static IntPtr _hookCreate = IntPtr.Zero;
        private static IntPtr _hookShow = IntPtr.Zero;
        private static uint _selfPid = 0;
        private static readonly ManualResetEvent _startedEvent = new ManualResetEvent(false);

        public static bool IsHookRunning
        {
            get { return _running; }
        }

        public static void Configure(bool armed, bool preCloak, string[] targetNames, string[] safeParents, string[] allowNames)
        {
            _armed = armed;
            _preCloak = preCloak;
            lock (_cfgLock)
            {
                _targetNames.Clear();
                if (targetNames != null)
                {
                    foreach (string s in targetNames)
                    {
                        if (!string.IsNullOrEmpty(s)) _targetNames.Add(s.Trim().ToLowerInvariant());
                    }
                }
                _safeParents.Clear();
                if (safeParents != null)
                {
                    foreach (string s in safeParents)
                    {
                        if (!string.IsNullOrEmpty(s)) _safeParents.Add(s.Trim().ToLowerInvariant());
                    }
                }
                _allowNames.Clear();
                if (allowNames != null)
                {
                    foreach (string s in allowNames)
                    {
                        if (!string.IsNullOrEmpty(s)) _allowNames.Add(s.Trim().ToLowerInvariant());
                    }
                }
            }
        }

        public static bool StartHook()
        {
            if (_running) return true;
            _selfPid = GetCurrentProcessId();
            _startedEvent.Reset();
            _hookThread = new Thread(new ThreadStart(HookLoop));
            _hookThread.IsBackground = true;
            _hookThread.Name = "FlashGuardAegisHookThread";
            _hookThread.Start();
            _startedEvent.WaitOne(5000);
            return _running;
        }

        public static void StopHook()
        {
            uint tid = _hookThreadId;
            if (tid != 0)
            {
                PostThreadMessage(tid, WM_QUIT, IntPtr.Zero, IntPtr.Zero);
            }
            if (_hookThread != null && _hookThread.IsAlive)
            {
                _hookThread.Join(3000);
            }
            _running = false;
            _hookThreadId = 0;
        }

        private static void HookLoop()
        {
            _hookThreadId = GetCurrentThreadId();
            _delegateRef = new WinEventDelegate(OnWinEvent);
            uint flags = WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
            _hookCreate = SetWinEventHook(EVENT_OBJECT_CREATE, EVENT_OBJECT_CREATE, IntPtr.Zero, _delegateRef, 0, 0, flags);
            _hookShow   = SetWinEventHook(EVENT_OBJECT_SHOW,   EVENT_OBJECT_SHOW,   IntPtr.Zero, _delegateRef, 0, 0, flags);
            _running = (_hookCreate != IntPtr.Zero) || (_hookShow != IntPtr.Zero);
            _startedEvent.Set();

            if (_running)
            {
                MSG msg;
                while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
                {
                    TranslateMessage(ref msg);
                    DispatchMessage(ref msg);
                }
            }

            if (_hookCreate != IntPtr.Zero) { UnhookWinEvent(_hookCreate); _hookCreate = IntPtr.Zero; }
            if (_hookShow != IntPtr.Zero)   { UnhookWinEvent(_hookShow);   _hookShow = IntPtr.Zero; }
            _running = false;
            _delegateRef = null;
        }

        private static string GetWindowClass(IntPtr hwnd)
        {
            StringBuilder sb = new StringBuilder(256);
            int len = GetClassName(hwnd, sb, sb.Capacity);
            return len > 0 ? sb.ToString() : string.Empty;
        }

        private static string GetWindowCaption(IntPtr hwnd)
        {
            StringBuilder sb = new StringBuilder(512);
            int len = GetWindowText(hwnd, sb, sb.Capacity);
            return len > 0 ? sb.ToString() : string.Empty;
        }

        private static void OnWinEvent(
            IntPtr hWinEventHook,
            uint eventType,
            IntPtr hwnd,
            int idObject,
            int idChild,
            uint dwEventThread,
            uint dwmsEventTime)
        {
            try
            {
                if (!_armed || hwnd == IntPtr.Zero || idObject != 0 || idChild != 0)
                {
                    return;
                }

                string cls = GetWindowClass(hwnd);
                if (!string.Equals(cls, "ConsoleWindowClass", StringComparison.OrdinalIgnoreCase))
                {
                    return;
                }

                uint pid = 0;
                GetWindowThreadProcessId(hwnd, out pid);
                if (pid == 0 || pid == _selfPid)
                {
                    return;
                }

                IntPtr fg = GetForegroundWindow();
                uint fgPid = 0;
                if (fg != IntPtr.Zero)
                {
                    GetWindowThreadProcessId(fg, out fgPid);
                }

                bool preCloaked = false;
                if (_preCloak && pid != fgPid)
                {
                    string procName = NormalizeProcName(GetImagePathByPid(pid));
                    bool isTarget = false;
                    bool isAllowed = false;
                    bool hasSafeParent = false;

                    lock (_cfgLock)
                    {
                        if (!string.IsNullOrEmpty(procName))
                        {
                            isTarget = _targetNames.Contains(procName);
                            isAllowed = _allowNames.Contains(procName);
                        }
                    }

                    if (isTarget && !isAllowed)
                    {
                        ProcNode[] tree = GetProcessTree(pid, 2);
                        if (tree.Length >= 2)
                        {
                            string parentBase = NormalizeProcName(tree[1].Name);
                            lock (_cfgLock)
                            {
                                hasSafeParent = _safeParents.Contains(parentBase);
                            }
                        }
                        if (!hasSafeParent)
                        {
                            ShowWindowAsync(hwnd, SW_HIDE);
                            preCloaked = true;
                        }
                    }
                }

                if (_queue.Count < 2048)
                {
                    HookEvent ev = new HookEvent();
                    ev.Hwnd = hwnd;
                    ev.Pid = pid;
                    ev.EventType = eventType;
                    ev.ClassName = cls;
                    ev.WindowTitle = GetWindowCaption(hwnd);
                    ev.PreCloaked = preCloaked;
                    ev.TimestampUtc = DateTime.UtcNow.ToString("o");
                    _queue.Enqueue(ev);
                }
            }
            catch
            {
                // Never throw out of WinEventHook callback
            }
        }

        public static HookEvent DequeueEvent()
        {
            HookEvent ev;
            if (_queue.TryDequeue(out ev))
            {
                return ev;
            }
            return null;
        }

        public static bool HideWindow(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
            return ShowWindowAsync(hwnd, SW_HIDE);
        }

        public static bool RevealWindow(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
            return ShowWindowAsync(hwnd, SW_SHOW);
        }

        public static bool KillPid(uint pid)
        {
            if (pid == 0 || pid == _selfPid) return false;
            IntPtr hProc = OpenProcess(PROCESS_TERMINATE, false, pid);
            if (hProc == IntPtr.Zero) return false;
            try
            {
                return TerminateProcess(hProc, 1);
            }
            finally
            {
                CloseHandle(hProc);
            }
        }

        public static string NormalizeProcName(string pathOrName)
        {
            if (string.IsNullOrEmpty(pathOrName)) return string.Empty;
            string name = pathOrName;
            try
            {
                name = Path.GetFileName(pathOrName);
            }
            catch
            {
                // Keep raw value
            }
            name = name.Trim().ToLowerInvariant();
            if (name.EndsWith(".exe"))
            {
                name = name.Substring(0, name.Length - 4);
            }
            return name;
        }

        public static string GetImagePathByPid(uint pid)
        {
            if (pid == 0) return string.Empty;
            IntPtr hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (hProc == IntPtr.Zero) return string.Empty;
            try
            {
                StringBuilder sb = new StringBuilder(1024);
                uint sz = (uint)sb.Capacity;
                if (QueryFullProcessImageNameW(hProc, 0, sb, ref sz))
                {
                    return sb.ToString();
                }
                return string.Empty;
            }
            finally
            {
                CloseHandle(hProc);
            }
        }

        public static Dictionary<uint, ProcNode> SnapshotProcesses()
        {
            Dictionary<uint, ProcNode> map = new Dictionary<uint, ProcNode>();
            IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if (snap == INVALID_HANDLE_VALUE || snap == IntPtr.Zero)
            {
                return map;
            }
            try
            {
                PROCESSENTRY32W entry = new PROCESSENTRY32W();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                if (Process32FirstW(snap, ref entry))
                {
                    do
                    {
                        ProcNode node = new ProcNode();
                        node.Pid = entry.th32ProcessID;
                        node.ParentPid = entry.th32ParentProcessID;
                        node.Name = entry.szExeFile ?? string.Empty;
                        node.ImagePath = string.Empty;
                        node.Depth = 0;
                        map[node.Pid] = node;
                    }
                    while (Process32NextW(snap, ref entry));
                }
            }
            finally
            {
                CloseHandle(snap);
            }
            return map;
        }

        public static ProcNode[] GetProcessTree(uint startPid, int maxDepth)
        {
            if (maxDepth < 1) maxDepth = 1;
            if (maxDepth > 8) maxDepth = 8;

            Dictionary<uint, ProcNode> map = SnapshotProcesses();
            List<ProcNode> chain = new List<ProcNode>();
            HashSet<uint> visited = new HashSet<uint>();
            uint cur = startPid;

            for (int depth = 0; depth < maxDepth; depth++)
            {
                if (cur == 0 || visited.Contains(cur)) break;
                visited.Add(cur);
                ProcNode node;
                if (!map.TryGetValue(cur, out node)) break;
                node.Depth = depth;
                node.ImagePath = GetImagePathByPid(cur);
                chain.Add(node);
                cur = node.ParentPid;
            }
            return chain.ToArray();
        }

        public static string ComputeFileSha256(string filePath)
        {
            if (string.IsNullOrEmpty(filePath) || !File.Exists(filePath))
            {
                return string.Empty;
            }
            try
            {
                using (FileStream fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    using (SHA256 sha = SHA256.Create())
                    {
                        byte[] hash = sha.ComputeHash(fs);
                        StringBuilder sb = new StringBuilder(hash.Length * 2);
                        for (int i = 0; i < hash.Length; i++)
                        {
                            sb.Append(hash[i].ToString("x2"));
                        }
                        return sb.ToString();
                    }
                }
            }
            catch
            {
                return string.Empty;
            }
        }
    }
}
'@

function Initialize-AegisEngine {
    if (-not ('FlashGuardAegis.NativeEngine' -as [type])) {
        Add-Type -TypeDefinition $script:AegisCSharp -Language CSharp -ReferencedAssemblies @('System', 'System.Core')
    }
}

# ===========================================================================
# SHA-256 + Authenticode Signature Cache
# ===========================================================================
$script:SigCache = @{}

function Load-SigCache {
    $script:SigCache = @{}
    $raw = Read-JsonSafe -Path $script:SigCachePath
    if ($null -ne $raw) {
        foreach ($prop in $raw.PSObject.Properties) {
            $script:SigCache[$prop.Name] = $prop.Value
        }
    }
}

function Save-SigCache {
    try {
        Ensure-Directories
        Write-AtomicJson -Path $script:SigCachePath -Data $script:SigCache
    } catch {
        Write-ErrorLog ('Save-SigCache failed: ' + $_.Exception.Message)
    }
}

function Get-SigCacheKey {
    param(
        [string]$Path,
        [long]$Length,
        [long]$LastWriteTicks
    )
    return ('{0}|{1}|{2}' -f $Path.ToLowerInvariant(), $Length, $LastWriteTicks)
}

function Get-FileSignatureInfo {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath)) {
        return [PSCustomObject]@{
            Path       = $FilePath
            Sha256     = ''
            SigStatus  = 'Missing'
            Publisher  = ''
            CachedAt   = [DateTime]::UtcNow.ToString('o')
        }
    }
    try {
        $fi = New-Object System.IO.FileInfo($FilePath)
        $key = Get-SigCacheKey -Path $fi.FullName -Length $fi.Length -LastWriteTicks $fi.LastWriteTimeUtc.Ticks
        if ($script:SigCache.ContainsKey($key)) {
            return $script:SigCache[$key]
        }

        $sha = ''
        if ('FlashGuardAegis.NativeEngine' -as [type]) {
            $sha = [FlashGuardAegis.NativeEngine]::ComputeFileSha256($fi.FullName)
        } else {
            $h = Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue
            if ($h) { $sha = $h.Hash.ToLowerInvariant() }
        }

        $sigStatus = 'Unknown'
        $publisher = ''
        try {
            $sig = Get-AuthenticodeSignature -LiteralPath $fi.FullName -ErrorAction Stop
            $sigStatus = [string]$sig.Status
            if ($sig.SignerCertificate -and $sig.SignerCertificate.Subject) {
                if ($sig.SignerCertificate.Subject -match 'CN=("([^"]+)"|([^,]+))') {
                    if ($Matches[2]) { $publisher = $Matches[2] } else { $publisher = $Matches[3] }
                } else {
                    $publisher = [string]$sig.SignerCertificate.Subject
                }
            }
        } catch {
            $sigStatus = 'Error'
        }

        $entry = [PSCustomObject]@{
            Path      = $fi.FullName
            Sha256    = $sha
            SigStatus = $sigStatus
            Publisher = $publisher
            CachedAt  = [DateTime]::UtcNow.ToString('o')
        }
        $script:SigCache[$key] = $entry
        return $entry
    } catch {
        return [PSCustomObject]@{
            Path      = $FilePath
            Sha256    = ''
            SigStatus = 'Error'
            Publisher = ''
            CachedAt  = [DateTime]::UtcNow.ToString('o')
        }
    }
}

# ===========================================================================
# Pure Scoring & Decision Engine (also directly tested by selftest)
# ===========================================================================
function Get-NormalizedBaseName {
    param([string]$NameOrPath)
    if ([string]::IsNullOrWhiteSpace($NameOrPath)) { return '' }
    $leaf = [System.IO.Path]::GetFileName($NameOrPath)
    if ([string]::IsNullOrWhiteSpace($leaf)) { $leaf = $NameOrPath }
    return $leaf.Trim().ToLowerInvariant().Replace('.exe', '')
}

function Test-IsCriticalProcess {
    param([string]$NameOrPath)
    $base = Get-NormalizedBaseName -NameOrPath $NameOrPath
    return ($script:CriticalProcesses -contains $base)
}

function Test-IsSafeParent {
    param([string]$ParentNameOrPath)
    $base = Get-NormalizedBaseName -NameOrPath $ParentNameOrPath
    return ($script:SafeParentProcesses -contains $base)
}

function Test-IsInWarmup {
    param(
        [DateTime]$StartUtc,
        [DateTime]$NowUtc,
        [int]$WarmupSeconds
    )
    if ($WarmupSeconds -le 0) { return $false }
    return (($NowUtc - $StartUtc).TotalSeconds -lt $WarmupSeconds)
}

function Test-IsInCooldown {
    param(
        [hashtable]$CooldownMap,
        [string]$Key,
        [DateTime]$NowUtc,
        [int]$CooldownSeconds
    )
    if ($CooldownSeconds -le 0) { return $false }
    if ($CooldownMap.ContainsKey($Key)) {
        $elapsed = ($NowUtc - [DateTime]$CooldownMap[$Key]).TotalSeconds
        if ($elapsed -lt $CooldownSeconds) {
            return $true
        }
    }
    return $false
}

function Get-ConfidenceScore {
    param(
        [string]$ProcessName,
        [string]$ImagePath,
        [string]$ParentName,
        [string]$SigStatus,
        [string]$Publisher,
        [string]$WindowClass,
        [bool]$IsForeground,
        [bool]$InWarmup,
        [PSCustomObject]$Config
    )
    $score = 0
    $reasons = New-Object System.Collections.Generic.List[string]
    $base = Get-NormalizedBaseName -NameOrPath $ProcessName
    $parentBase = Get-NormalizedBaseName -NameOrPath $ParentName

    if (Test-IsCriticalProcess -NameOrPath $base) {
        return [PSCustomObject]@{ Score = 0; Protected = $true; Reasons = @('critical-system-process') }
    }

    if (@($Config.AllowProcessNames) -contains $base) {
        return [PSCustomObject]@{ Score = 0; Protected = $true; Reasons = @('allowlist-name') }
    }

    if (-not [string]::IsNullOrWhiteSpace($ImagePath)) {
        foreach ($ap in @($Config.AllowPaths)) {
            if (-not [string]::IsNullOrWhiteSpace($ap) -and $ImagePath.StartsWith($ap, [StringComparison]::OrdinalIgnoreCase)) {
                return [PSCustomObject]@{ Score = 0; Protected = $true; Reasons = @('allowlist-path') }
            }
        }
    }

    foreach ($rule in @($Config.SuppressRules)) {
        if (-not [string]::IsNullOrWhiteSpace($rule)) {
            $matchName = ($base -eq $rule) -or ($parentBase -eq $rule)
            $matchPath = (-not [string]::IsNullOrWhiteSpace($ImagePath)) -and ($ImagePath.ToLowerInvariant().Contains($rule))
            if ($matchName -or $matchPath) {
                $score += 60
                $reasons.Add('suppress-rule:' + $rule)
                break
            }
        }
    }

    if ($WindowClass -ieq 'ConsoleWindowClass') {
        $score += 20
        $reasons.Add('console-window-class')
    }
    if ($script:TargetConsoleProcesses -contains $base) {
        $score += 20
        $reasons.Add('target-console-proc')
    }

    if (Test-IsSafeParent -ParentNameOrPath $parentBase) {
        $score -= 40
        $reasons.Add('safe-parent:' + $parentBase)
    } elseif ($parentBase -in @('svchost', 'taskeng', 'services', 'wmiprvse', 'taskhostw')) {
        $score += 25
        $reasons.Add('background-parent:' + $parentBase)
    } elseif (-not [string]::IsNullOrWhiteSpace($parentBase)) {
        $score += 10
        $reasons.Add('non-shell-parent:' + $parentBase)
    }

    if (-not [string]::IsNullOrWhiteSpace($ImagePath)) {
        $lp = $ImagePath.ToLowerInvariant()
        if ($lp -match '\\(temp|tmp|appdata\\local\\temp|downloads|programdata\\[^\\]+\\cache)\\') {
            $score += 30
            $reasons.Add('suspicious-location')
        }
    }

    if ($SigStatus -ieq 'Valid') {
        $trusted = $false
        foreach ($pub in @($Config.TrustedPublishers)) {
            if (-not [string]::IsNullOrWhiteSpace($pub) -and $Publisher -like ('*' + $pub + '*')) {
                $trusted = $true
                break
            }
        }
        if ($trusted) {
            $score -= 10
            $reasons.Add('trusted-publisher')
        } else {
            $score -= 15
            $reasons.Add('valid-signature')
        }
    } elseif ($SigStatus -in @('NotSigned', 'HashMismatch', 'NotTrusted', 'UnknownError')) {
        $score += 25
        $reasons.Add('untrusted-signature:' + $SigStatus)
    }

    if ($Config.Mode -ieq 'strict') {
        $score += 15
        $reasons.Add('strict-mode-delta')
    }

    if ($IsForeground) {
        $score -= 35
        $reasons.Add('foreground-window')
    }

    if ($InWarmup) {
        $score -= 15
        $reasons.Add('warmup-damping')
    }

    $score = [Math]::Max(0, [Math]::Min(100, $score))
    return [PSCustomObject]@{
        Score     = $score
        Protected = $false
        Reasons   = @($reasons)
    }
}

function Resolve-ActionDecision {
    param(
        [int]$Score,
        [bool]$Protected,
        [PSCustomObject]$Config
    )
    if ($Protected) { return 'allow' }
    if ($Config.Mode -ieq 'learn') { return 'log' }
    if ($Config.Mode -in @('total', 'strict') -and $Score -ge [int]$Config.KillAt) {
        return 'kill'
    }
    if ($Score -ge [int]$Config.CloakAt) {
        return 'cloak'
    }
    return 'allow'
}

# ===========================================================================
# Actions: Daemon
# ===========================================================================
function Invoke-Daemon {
    Ensure-Directories
    Initialize-AegisEngine
    Load-SigCache

    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, $script:MutexName, [ref]$createdNew)
    if (-not $createdNew) {
        Write-Warning 'FlashGuard v8 Aegis daemon is already running.'
        return
    }

    try {
        $cfg = Load-Config
        $ctrl = Get-ControlState
        $cfgMtime = if (Test-Path -LiteralPath $script:ConfigPath) { (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc } else { [DateTime]::MinValue }
        $ctrlMtime = if (Test-Path -LiteralPath $script:ControlPath) { (Get-Item -LiteralPath $script:ControlPath).LastWriteTimeUtc } else { [DateTime]::MinValue }
        $startUtc = [DateTime]::UtcNow
        $cooldownMap = @{}
        $counters = [ordered]@{
            Seen    = 0
            Cloaked = 0
            Killed  = 0
            Allowed = 0
            Logged  = 0
        }
        $lastEventSummary = $null
        $sigSaveCounter = 0

        [FlashGuardAegis.NativeEngine]::Configure(
            [bool]$ctrl.Armed,
            ($cfg.PreCloakEnabled -and ($cfg.Mode -ne 'learn')),
            $script:TargetConsoleProcesses,
            $script:SafeParentProcesses,
            @($cfg.AllowProcessNames)
        )

        $hookOk = [FlashGuardAegis.NativeEngine]::StartHook()
        if (-not $hookOk) {
            throw 'Failed to register SetWinEventHook (check interactive session).'
        }

        $nextHeartbeat = [DateTime]::UtcNow
        $nextConfigCheck = [DateTime]::UtcNow

        while ($true) {
            $nowUtc = [DateTime]::UtcNow

            if ($nowUtc -ge $nextConfigCheck) {
                $nextConfigCheck = $nowUtc.AddSeconds(2)
                $reloaded = $false
                if (Test-Path -LiteralPath $script:ConfigPath) {
                    $newMtime = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
                    if ($newMtime -ne $cfgMtime) {
                        $cfgMtime = $newMtime
                        $cfg = Load-Config
                        $reloaded = $true
                    }
                }
                if (Test-Path -LiteralPath $script:ControlPath) {
                    $newCtrlMtime = (Get-Item -LiteralPath $script:ControlPath).LastWriteTimeUtc
                    if ($newCtrlMtime -ne $ctrlMtime) {
                        $ctrlMtime = $newCtrlMtime
                        $ctrl = Get-ControlState
                        $reloaded = $true
                    }
                }
                if ($reloaded) {
                    [FlashGuardAegis.NativeEngine]::Configure(
                        [bool]$ctrl.Armed,
                        ($cfg.PreCloakEnabled -and ($cfg.Mode -ne 'learn')),
                        $script:TargetConsoleProcesses,
                        $script:SafeParentProcesses,
                        @($cfg.AllowProcessNames)
                    )
                }
            }

            $processed = 0
            while ($processed -lt 32) {
                $ev = [FlashGuardAegis.NativeEngine]::DequeueEvent()
                if ($null -eq $ev) { break }
                $processed++
                $counters['Seen']++

                $cooldownKey = '{0}:{1}' -f $ev.Pid, $ev.Hwnd.ToInt64()
                if (Test-IsInCooldown -CooldownMap $cooldownMap -Key $cooldownKey -NowUtc $nowUtc -CooldownSeconds ([int]$cfg.CooldownSeconds)) {
                    continue
                }
                $cooldownMap[$cooldownKey] = $nowUtc

                $tree = [FlashGuardAegis.NativeEngine]::GetProcessTree($ev.Pid, [int]$cfg.MaxTreeDepth)
                $procName = if ($tree.Length -ge 1) { $tree[0].Name } else { '' }
                $imgPath  = if ($tree.Length -ge 1) { $tree[0].ImagePath } else { '' }
                $parentName = if ($tree.Length -ge 2) { $tree[1].Name } else { '' }
                $chainNames = @($tree | ForEach-Object { '{0}({1})' -f $_.Name, $_.Pid })

                $sigInfo = Get-FileSignatureInfo -FilePath $imgPath
                $fgHwnd = [FlashGuardAegis.NativeEngine]::GetForegroundWindow()
                $isFg = ($fgHwnd -eq $ev.Hwnd)
                $inWarmup = Test-IsInWarmup -StartUtc $startUtc -NowUtc $nowUtc -WarmupSeconds ([int]$cfg.WarmupSeconds)

                $eval = Get-ConfidenceScore `
                    -ProcessName $procName `
                    -ImagePath $imgPath `
                    -ParentName $parentName `
                    -SigStatus $sigInfo.SigStatus `
                    -Publisher $sigInfo.Publisher `
                    -WindowClass $ev.ClassName `
                    -IsForeground $isFg `
                    -InWarmup $inWarmup `
                    -Config $cfg

                $decision = Resolve-ActionDecision -Score $eval.Score -Protected $eval.Protected -Config $cfg

                if ($decision -eq 'allow') {
                    if ($ev.PreCloaked) {
                        [FlashGuardAegis.NativeEngine]::RevealWindow($ev.Hwnd) | Out-Null
                    }
                    $counters['Allowed']++
                } elseif ($decision -eq 'log') {
                    if ($ev.PreCloaked) {
                        [FlashGuardAegis.NativeEngine]::RevealWindow($ev.Hwnd) | Out-Null
                    }
                    $counters['Logged']++
                } elseif ($decision -eq 'cloak') {
                    if (-not $ev.PreCloaked) {
                        [FlashGuardAegis.NativeEngine]::HideWindow($ev.Hwnd) | Out-Null
                    }
                    $counters['Cloaked']++
                    Write-AtomicJson -Path $script:LastActionPath -Data ([ordered]@{
                        Action      = 'cloak'
                        Hwnd        = $ev.Hwnd.ToInt64()
                        Pid         = $ev.Pid
                        ProcessName = $procName
                        ImagePath   = $imgPath
                        WindowTitle = $ev.WindowTitle
                        Timestamp   = $ev.TimestampUtc
                    })
                } elseif ($decision -eq 'kill') {
                    $baseProc = Get-NormalizedBaseName -NameOrPath $procName
                    if ((Test-IsCriticalProcess -NameOrPath $baseProc) -or ($baseProc -eq 'conhost')) {
                        if (-not $ev.PreCloaked) {
                            [FlashGuardAegis.NativeEngine]::HideWindow($ev.Hwnd) | Out-Null
                        }
                        $counters['Cloaked']++
                        $decision = 'cloak'
                    } else {
                        $killed = [FlashGuardAegis.NativeEngine]::KillPid($ev.Pid)
                        if ($killed) {
                            $counters['Killed']++
                            Write-AtomicJson -Path $script:LastActionPath -Data ([ordered]@{
                                Action      = 'kill'
                                Hwnd        = $ev.Hwnd.ToInt64()
                                Pid         = $ev.Pid
                                ProcessName = $procName
                                ImagePath   = $imgPath
                                WindowTitle = $ev.WindowTitle
                                Timestamp   = $ev.TimestampUtc
                            })
                        } else {
                            if (-not $ev.PreCloaked) {
                                [FlashGuardAegis.NativeEngine]::HideWindow($ev.Hwnd) | Out-Null
                            }
                            $counters['Cloaked']++
                            $decision = 'cloak'
                        }
                    }
                }

                $record = [ordered]@{
                    Timestamp  = $ev.TimestampUtc
                    Pid        = $ev.Pid
                    Process    = $procName
                    Parent     = $parentName
                    Path       = $imgPath
                    Title      = $ev.WindowTitle
                    Sha256     = $sigInfo.Sha256
                    SigStatus  = $sigInfo.SigStatus
                    Publisher  = $sigInfo.Publisher
                    Score      = $eval.Score
                    Decision   = $decision
                    PreCloaked = $ev.PreCloaked
                    Reasons    = $eval.Reasons
                    Chain      = $chainNames
                }
                Append-EventLog -EventObj $record
                $lastEventSummary = $record

                $sigSaveCounter++
                if ($sigSaveCounter -ge 10) {
                    $sigSaveCounter = 0
                    Save-SigCache
                }
            }

            if ($nowUtc -ge $nextHeartbeat) {
                $nextHeartbeat = $nowUtc.AddSeconds(1)
                $statusObj = [ordered]@{
                    Version     = $script:FGVersion
                    Pid         = $PID
                    StartedAt   = $startUtc.ToString('o')
                    HeartbeatAt = $nowUtc.ToString('o')
                    Armed       = [bool]$ctrl.Armed
                    Mode        = [string]$cfg.Mode
                    HookRunning = [FlashGuardAegis.NativeEngine]::IsHookRunning
                    Counters    = $counters
                    LastEvent   = $lastEventSummary
                }
                Write-AtomicJson -Path $script:StatusPath -Data $statusObj

                if ($cooldownMap.Count -gt 512) {
                    $cutoff = $nowUtc.AddSeconds(-[Math]::Max(60, [int]$cfg.CooldownSeconds * 2))
                    $staleKeys = @($cooldownMap.Keys | Where-Object { [DateTime]$cooldownMap[$_] -lt $cutoff })
                    foreach ($sk in $staleKeys) { $cooldownMap.Remove($sk) }
                }
            }

            Start-Sleep -Milliseconds 120
        }
    } catch {
        Write-ErrorLog ('Daemon fatal error: ' + $_.Exception.ToString())
        throw
    } finally {
        try { Save-SigCache } catch {}
        try { [FlashGuardAegis.NativeEngine]::StopHook() } catch {}
        try { $mutex.ReleaseMutex() } catch {}
        try { $mutex.Dispose() } catch {}
    }
}

# ===========================================================================
# Actions: Install / Uninstall + ACL Hardening
# ===========================================================================
function Set-HardenedAcl {
    param([string]$FolderPath)
    if (-not (Test-IsAdmin)) { return }
    try {
        $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)

        $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        $prop    = [Security.AccessControl.PropagationFlags]::None

        $rules = @(
            (New-Object System.Security.AccessControl.FileSystemAccessRule('NT AUTHORITY\SYSTEM', 'FullControl', $inherit, $prop, 'Allow')),
            (New-Object System.Security.AccessControl.FileSystemAccessRule('BUILTIN\Administrators', 'FullControl', $inherit, $prop, 'Allow')),
            (New-Object System.Security.AccessControl.FileSystemAccessRule($currentUser, 'Modify', $inherit, $prop, 'Allow'))
        )
        foreach ($r in $rules) {
            $acl.AddAccessRule($r) | Out-Null
        }
        Set-Acl -LiteralPath $FolderPath -AclObject $acl
    } catch {
        Write-Warning ('Could not apply hardened ACL: ' + $_.Exception.Message)
    }
}

function Invoke-Install {
    if (-not (Test-IsAdmin)) {
        Write-Error 'Install requires Administrator privileges. Launch "1 - INSTALLA.cmd".'
        exit 1
    }

    Ensure-Directories
    Set-HardenedAcl -FolderPath $script:BaseDir

    foreach ($lt in $script:LegacyTasks) {
        $existing = Get-ScheduledTask -TaskName $lt -ErrorAction SilentlyContinue
        if ($existing) {
            Stop-ScheduledTask -TaskName $lt -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $lt -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    $curTask = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($curTask) {
        Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }

    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        $srcFull = [System.IO.Path]::GetFullPath($PSCommandPath)
        $dstFull = [System.IO.Path]::GetFullPath($script:InstalledPs1)
        if ($srcFull -ine $dstFull) {
            Copy-Item -LiteralPath $srcFull -Destination $dstFull -Force
        }
    }

    if (-not (Test-Path -LiteralPath $script:ConfigPath)) {
        $cfg = Load-Config
        Write-AtomicJson -Path $script:ConfigPath -Data $cfg
    }
    Set-ControlState -Armed $true

    Initialize-AegisEngine

    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argsStr = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Action daemon' -f $script:InstalledPs1

    $taskAction = New-ScheduledTaskAction -Execute $psExe -Argument $argsStr
    $taskTrigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $taskPrincipal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $taskSettings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -RestartCount 3 `
        -RestartInterval (New-TimeSpan -Minutes 1)

    Register-ScheduledTask `
        -TaskName $script:TaskName `
        -Action $taskAction `
        -Trigger $taskTrigger `
        -Principal $taskPrincipal `
        -Settings $taskSettings `
        -Description 'FlashGuard v8 Aegis interactive console-flash protection daemon.' `
        -Force | Out-Null

    Start-ScheduledTask -TaskName $script:TaskName
    Start-Sleep -Seconds 2

    Write-Host ''
    Write-Host ('[OK] FlashGuard v{0} installed in {1}' -f $script:FGVersion, $script:BaseDir) -ForegroundColor Green
    Write-Host ('[OK] Scheduled Task "{0}" registered (LogonType Interactive).' -f $script:TaskName) -ForegroundColor Green
    Invoke-Status
}

function Invoke-Uninstall {
    if (-not (Test-IsAdmin)) {
        Write-Error 'Uninstall requires Administrator privileges. Launch "6 - RIMUOVI.cmd".'
        exit 1
    }

    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    if ($task) {
        Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host ('[OK] Removed Scheduled Task "{0}".' -f $script:TaskName) -ForegroundColor Green
    } else {
        Write-Host ('[INFO] Scheduled Task "{0}" was not registered.' -f $script:TaskName)
    }

    $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue
    foreach ($p in @($procs)) {
        if ($null -eq $p) { continue }
        $cmdLine = [string](Get-PropValue -Object $p -Name 'CommandLine' -Default '')
        if ($p.ProcessId -ne $PID -and $cmdLine -like '*flashguard.ps1*-Action daemon*') {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }

    if ($RemoveData -and (Test-Path -LiteralPath $script:BaseDir)) {
        Remove-Item -LiteralPath $script:BaseDir -Recurse -Force
        Write-Host ('[OK] Removed data directory: {0}' -f $script:BaseDir) -ForegroundColor Green
    } else {
        Write-Host ('[INFO] Data/quarantine preserved in: {0} (pass -RemoveData to delete).' -f $script:BaseDir)
    }
}

# ===========================================================================
# Actions: Status, Dashboard, Report, Restore, Mode, Arm/Disarm, Suppress
# ===========================================================================
function Invoke-Status {
    $cfg = Load-Config
    $ctrl = Get-ControlState
    $status = Read-JsonSafe -Path $script:StatusPath
    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue

    $alive = $false
    $ageSec = -1
    $hbStr = [string](Get-PropValue -Object $status -Name 'HeartbeatAt' -Default '')
    if (-not [string]::IsNullOrWhiteSpace($hbStr)) {
        try {
            $hb = [DateTime]::Parse($hbStr).ToUniversalTime()
            $ageSec = [Math]::Round(([DateTime]::UtcNow - $hb).TotalSeconds, 1)
            $alive = ($ageSec -ge 0 -and $ageSec -le 10)
        } catch {}
    }
    $daemonPid = Get-PropValue -Object $status -Name 'Pid' -Default '-'
    $counters = Get-PropValue -Object $status -Name 'Counters' -Default $null
    $lastEvent = Get-PropValue -Object $status -Name 'LastEvent' -Default $null

    Write-Host '================================================='
    Write-Host (' FlashGuard v{0} - STATO' -f $script:FGVersion)
    Write-Host '================================================='
    Write-Host (' Task       : {0}' -f $(if ($task) { $task.State } else { 'Not installed' }))
    Write-Host (' Daemon     : {0}' -f $(if ($alive) { "ONLINE (PID $daemonPid, hb ${ageSec}s)" } else { 'OFFLINE' }))
    Write-Host (' Armed      : {0}' -f $(if ($ctrl.Armed) { 'YES' } else { 'NO' }))
    Write-Host (' Mode       : {0}' -f $cfg.Mode)
    Write-Host (' Thresholds : CloakAt={0} | HighConf={1} | KillAt={2}' -f $cfg.CloakAt, $cfg.HighConfidence, $cfg.KillAt)
    Write-Host (' Data Dir   : {0}' -f $script:BaseDir)
    if ($null -ne $counters) {
        Write-Host (' Counters   : Seen={0} | Cloaked={1} | Killed={2} | Allowed={3} | Logged={4}' -f `
            (Get-PropValue $counters 'Seen' 0), `
            (Get-PropValue $counters 'Cloaked' 0), `
            (Get-PropValue $counters 'Killed' 0), `
            (Get-PropValue $counters 'Allowed' 0), `
            (Get-PropValue $counters 'Logged' 0))
    }
    if ($null -ne $lastEvent) {
        Write-Host (' Last Event : [{0}] {1} (PID {2}, score={3}, sig={4})' -f `
            (Get-PropValue $lastEvent 'Decision' '-'), `
            (Get-PropValue $lastEvent 'Process' '-'), `
            (Get-PropValue $lastEvent 'Pid' '-'), `
            (Get-PropValue $lastEvent 'Score' '-'), `
            (Get-PropValue $lastEvent 'SigStatus' '-'))
    }
    Write-Host '================================================='
}

function Invoke-Dashboard {
    $cfg = Load-Config
    $refreshMs = [int]$cfg.DashboardRefreshMs
    try { [Console]::CursorVisible = $false } catch {}
    Clear-Host
    try {
        while ($true) {
            try {
                if ([Console]::KeyAvailable) {
                    $key = [Console]::ReadKey($true)
                    if ($key.Key -eq [ConsoleKey]::Q -or $key.Key -eq [ConsoleKey]::Escape) {
                        break
                    }
                }
            } catch {}

            try { [Console]::SetCursorPosition(0, 0) } catch { Clear-Host }
            $status = Read-JsonSafe -Path $script:StatusPath
            $ctrl = Get-ControlState
            $cfg = Load-Config

            $width = 76
            $aliveTxt = 'OFFLINE'
            $hbStr = [string](Get-PropValue -Object $status -Name 'HeartbeatAt' -Default '')
            if (-not [string]::IsNullOrWhiteSpace($hbStr)) {
                try {
                    $hb = [DateTime]::Parse($hbStr).ToUniversalTime()
                    $age = [Math]::Round(([DateTime]::UtcNow - $hb).TotalSeconds, 1)
                    if ($age -ge 0 -and $age -le 10) {
                        $aliveTxt = ('ONLINE (PID {0}, hb {1}s, hook={2})' -f `
                            (Get-PropValue $status 'Pid' '-'), $age, (Get-PropValue $status 'HookRunning' $false))
                    }
                } catch {}
            }

            $lines = New-Object System.Collections.Generic.List[string]
            $lines.Add(('=' * $width))
            $lines.Add((' FLASHGUARD v{0} - LIVE DASHBOARD (Q = Esci)' -f $script:FGVersion).PadRight($width))
            $lines.Add(('=' * $width))
            $lines.Add((' Stato Demone : {0}' -f $aliveTxt).PadRight($width))
            $lines.Add((' Armed / Mode : {0}  |  Mode={1}  |  CloakAt={2}  KillAt={3}' -f $ctrl.Armed, $cfg.Mode, $cfg.CloakAt, $cfg.KillAt).PadRight($width))
            $c = Get-PropValue -Object $status -Name 'Counters' -Default $null
            if ($null -ne $c) {
                $lines.Add((' Contatori    : Seen={0}  Cloaked={1}  Killed={2}  Allowed={3}  Logged={4}' -f `
                    (Get-PropValue $c 'Seen' 0), `
                    (Get-PropValue $c 'Cloaked' 0), `
                    (Get-PropValue $c 'Killed' 0), `
                    (Get-PropValue $c 'Allowed' 0), `
                    (Get-PropValue $c 'Logged' 0)).PadRight($width))
            } else {
                $lines.Add(' Contatori    : (nessun dato ancora)'.PadRight($width))
            }
            $lines.Add(('-' * $width))
            $lines.Add(' ULTIMI EVENTI (max 12):'.PadRight($width))

            if (Test-Path -LiteralPath $script:EventsLogPath) {
                $tail = Get-Content -LiteralPath $script:EventsLogPath -Tail 12 -ErrorAction SilentlyContinue
                foreach ($row in @($tail)) {
                    try {
                        $obj = $row | ConvertFrom-Json
                        $ts = [string](Get-PropValue $obj 'Timestamp' '')
                        if ($ts.Length -ge 19) { $ts = $ts.Substring(11, 8) }
                        $txt = (' {0} [{1,-7}] {2,-14} pid={3,-6} sc={4,-3} sig={5}' -f `
                            $ts, `
                            (Get-PropValue $obj 'Decision' '-'), `
                            (Get-PropValue $obj 'Process' '-'), `
                            (Get-PropValue $obj 'Pid' '-'), `
                            (Get-PropValue $obj 'Score' '-'), `
                            (Get-PropValue $obj 'SigStatus' '-'))
                        if ($txt.Length -gt $width) { $txt = $txt.Substring(0, $width) }
                        $lines.Add($txt.PadRight($width))
                    } catch {}
                }
            } else {
                $lines.Add(' (events.jsonl ancora vuoto)'.PadRight($width))
            }
            while ($lines.Count -lt 22) {
                $lines.Add((' ' * $width))
            }
            $lines.Add(('=' * $width))

            Write-Host ($lines -join "`n")
            Start-Sleep -Milliseconds $refreshMs
        }
    } finally {
        try { [Console]::CursorVisible = $true } catch {}
    }
}

function Invoke-Report {
    Load-SigCache
    Write-Host '================================================='
    Write-Host (' FlashGuard v{0} - REPORT FIRME & SHA-256' -f $script:FGVersion)
    Write-Host '================================================='
    if ($script:SigCache.Count -eq 0) {
        Write-Host ' Cache firme vuota (nessun evento registrato ancora).'
        return
    }
    $items = @($script:SigCache.Values | Sort-Object SigStatus, Path)
    Write-Host (' Voci in cache: {0}' -f $items.Count)
    Write-Host ''
    $items | Select-Object `
        @{N='Stato'; E={$_.SigStatus}}, `
        @{N='Publisher'; E={ if ($_.Publisher) { $_.Publisher } else { '-' } }}, `
        @{N='SHA256'; E={ if ($_.Sha256 -and $_.Sha256.Length -ge 16) { $_.Sha256.Substring(0,16) + '...' } else { '-' } }}, `
        @{N='Path'; E={$_.Path}} | Format-Table -AutoSize
}

function Invoke-Restore {
    Initialize-AegisEngine
    $last = Read-JsonSafe -Path $script:LastActionPath
    if ($null -eq $last) {
        Write-Host '[INFO] Nessuna azione recente da annullare (last-action.json assente).'
        return
    }
    $act = [string](Get-PropValue $last 'Action' '')
    $pname = [string](Get-PropValue $last 'ProcessName' '')
    $ppid = Get-PropValue $last 'Pid' '-'
    $pts = [string](Get-PropValue $last 'Timestamp' '')
    Write-Host ('Ultima azione: {0} | {1} (PID {2}) | {3}' -f $act, $pname, $ppid, $pts)
    if ($act -eq 'cloak') {
        $hwndVal = [long](Get-PropValue $last 'Hwnd' 0)
        $hwnd = [IntPtr]::new($hwndVal)
        if ([FlashGuardAegis.NativeEngine]::RevealWindow($hwnd)) {
            Write-Host ('[OK] Finestra ripristinata (HWND={0}).' -f $hwndVal) -ForegroundColor Green
        } else {
            Write-Warning 'Finestra non piu disponibile (processo terminato o HWND non valido).'
        }
    } elseif ($act -eq 'kill') {
        $img = [string](Get-PropValue $last 'ImagePath' '')
        if ($img -and (Test-Path -LiteralPath $img)) {
            Start-Process -FilePath $img | Out-Null
            Write-Host ('[OK] Processo riavviato: {0}' -f $img) -ForegroundColor Green
        } else {
            Write-Warning 'Percorso eseguibile non disponibile per il riavvio.'
        }
    }
}

function Invoke-SetMode {
    param([string]$NewMode)
    $m = $NewMode.Trim().ToLowerInvariant()
    if ($script:ValidModes -notcontains $m) {
        Write-Error ('Modalita non valida: {0}. Valori: {1}' -f $NewMode, ($script:ValidModes -join ', '))
        exit 1
    }
    Ensure-Directories
    $cfg = Load-Config
    $cfg.Mode = $m
    Write-AtomicJson -Path $script:ConfigPath -Data $cfg
    Write-Host ('[OK] Mode aggiornata a "{0}" (hot-reload attivo).' -f $m) -ForegroundColor Green
}

function Invoke-Suppress {
    param([string]$RuleTarget)
    if ([string]::IsNullOrWhiteSpace($RuleTarget)) {
        Write-Error 'Specificare -Target <nome_processo_o_percorso>.'
        exit 1
    }
    Ensure-Directories
    $cfg = Load-Config
    $norm = $RuleTarget.Trim().ToLowerInvariant()
    $rules = New-Object System.Collections.Generic.List[string]
    foreach ($r in @($cfg.SuppressRules)) { $rules.Add([string]$r) }
    if (-not $rules.Contains($norm)) {
        $rules.Add($norm)
        $cfg.SuppressRules = @($rules)
        Write-AtomicJson -Path $script:ConfigPath -Data $cfg
    }
    Write-Host ('[OK] Regola suppress aggiunta: "{0}".' -f $norm) -ForegroundColor Green
}

# ===========================================================================
# Action: Root-Cause Hunter 360
# ===========================================================================
function Invoke-RootCause {
    Write-Host '================================================='
    Write-Host (' FlashGuard v{0} - ROOT-CAUSE HUNTER 360' -f $script:FGVersion)
    Write-Host '================================================='
    $findings = New-Object System.Collections.Generic.List[object]
    $susRegex = '(?i)(cmd\.exe|powershell\.exe|pwsh\.exe|wscript\.exe|cscript\.exe|mshta\.exe|\\temp\\|\\appdata\\|\\downloads\\)'

    $startupDirs = @(
        [Environment]::GetFolderPath('Startup'),
        [Environment]::GetFolderPath('CommonStartup')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    foreach ($sd in $startupDirs) {
        Get-ChildItem -LiteralPath $sd -File -ErrorAction SilentlyContinue | ForEach-Object {
            $findings.Add([PSCustomObject]@{
                Source = 'StartupFolder'
                Name   = $_.Name
                Detail = $_.FullName
                Risk   = if ($_.Extension -in @('.cmd', '.bat', '.vbs', '.js', '.ps1', '.hta')) { 'HIGH' } else { 'INFO' }
            })
        }
    }

    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($rk in $runKeys) {
        if (Test-Path -LiteralPath $rk) {
            $props = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
            if ($props) {
                foreach ($p in $props.PSObject.Properties) {
                    if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
                    $valStr = [string]$p.Value
                    if ($valStr -match $susRegex) {
                        $findings.Add([PSCustomObject]@{
                            Source = $rk
                            Name   = $p.Name
                            Detail = $valStr
                            Risk   = 'HIGH'
                        })
                    }
                }
            }
        }
    }

    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $_.TaskPath -notlike '\Microsoft\*' -and $_.TaskName -ne $script:TaskName
    } | ForEach-Object {
        $t = $_
        foreach ($act in @($t.Actions)) {
            $exec = [string](Get-PropValue -Object $act -Name 'Execute' -Default '')
            $arg  = [string](Get-PropValue -Object $act -Name 'Arguments' -Default '')
            $cmd = ('{0} {1}' -f $exec, $arg).Trim()
            if ($cmd -match $susRegex) {
                $findings.Add([PSCustomObject]@{
                    Source = 'ScheduledTask'
                    Name   = ($t.TaskPath + $t.TaskName)
                    Detail = $cmd
                    Risk   = 'HIGH'
                })
            }
        }
    }

    if ($findings.Count -eq 0) {
        Write-Host '[OK] Nessun trigger sospetto trovato in Startup, Run/RunOnce o Task non-Microsoft.' -ForegroundColor Green
        return
    }

    $findings | Format-Table Source, Risk, Name, Detail -AutoSize -Wrap

    if ($Quarantine) {
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
        $qDir = Join-Path $script:QuarantineDir $stamp
        New-Item -ItemType Directory -Path $qDir -Force | Out-Null
        $manifest = New-Object System.Collections.Generic.List[object]

        foreach ($f in $findings) {
            if ($f.Risk -ne 'HIGH') { continue }
            if ($f.Source -eq 'StartupFolder' -and (Test-Path -LiteralPath $f.Detail)) {
                $dst = Join-Path $qDir (Split-Path -Path $f.Detail -Leaf)
                $h = Get-FileHash -LiteralPath $f.Detail -Algorithm SHA256 -ErrorAction SilentlyContinue
                Move-Item -LiteralPath $f.Detail -Destination $dst -Force
                $manifest.Add([ordered]@{ Source = $f.Source; Original = $f.Detail; Quarantined = $dst; Sha256 = $(if ($h) { $h.Hash } else { '' }) })
            } elseif ($f.Source -like 'HK*' -and (Test-Path -LiteralPath $f.Source)) {
                $manifest.Add([ordered]@{ Source = $f.Source; Name = $f.Name; Value = $f.Detail })
                Remove-ItemProperty -LiteralPath $f.Source -Name $f.Name -ErrorAction SilentlyContinue
            } elseif ($f.Source -eq 'ScheduledTask') {
                $leafName = ($f.Name -replace '[^a-zA-Z0-9_-]', '_') + '.xml'
                $lastSlash = $f.Name.LastIndexOf('\')
                $tPath = if ($lastSlash -ge 0) { $f.Name.Substring(0, $lastSlash + 1) } else { '\' }
                $tName = if ($lastSlash -ge 0) { $f.Name.Substring($lastSlash + 1) } else { $f.Name }
                $xml = Export-ScheduledTask -TaskPath $tPath -TaskName $tName -ErrorAction SilentlyContinue
                if ($xml) {
                    [System.IO.File]::WriteAllText((Join-Path $qDir $leafName), $xml, [System.Text.Encoding]::UTF8)
                }
                Disable-ScheduledTask -TaskPath $tPath -TaskName $tName -ErrorAction SilentlyContinue | Out-Null
                $manifest.Add([ordered]@{ Source = $f.Source; Task = $f.Name; BackupXml = $leafName; Disabled = $true })
            }
        }
        Write-AtomicJson -Path (Join-Path $qDir 'manifest.json') -Data @($manifest)
        Write-Host ('[OK] Elementi HIGH isolati in quarantena: {0}' -f $qDir) -ForegroundColor Green
    } else {
        Write-Host '[INFO] Scansione read-only completata. Usa -Quarantine per isolare in sicurezza gli elementi HIGH.'
    }
}

# ===========================================================================
# Action: Diagnostics
# ===========================================================================
function Invoke-Diag {
    Write-Host '================================================='
    Write-Host (' FlashGuard v{0} - DIAGNOSTICA' -f $script:FGVersion)
    Write-Host '================================================='
    Write-Host (' OS            : {0}' -f [Environment]::OSVersion.VersionString)
    Write-Host (' PS Version    : {0} ({1})' -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition)
    Write-Host (' CLR Version   : {0}' -f [Environment]::Version)
    Write-Host (' Is Admin      : {0}' -f (Test-IsAdmin))
    Write-Host (' BaseDir       : {0} (exists={1})' -f $script:BaseDir, (Test-Path -LiteralPath $script:BaseDir))
    Write-Host (' config.json   : exists={0}' -f (Test-Path -LiteralPath $script:ConfigPath))
    try {
        Initialize-AegisEngine
        $tree = [FlashGuardAegis.NativeEngine]::GetProcessTree($PID, 8)
        Write-Host (' C# Engine     : OK (self-tree depth={0})' -f $tree.Length) -ForegroundColor Green
    } catch {
        Write-Host (' C# Engine     : FAIL - {0}' -f $_.Exception.Message) -ForegroundColor Red
    }
    Invoke-Status
    if (Test-Path -LiteralPath $script:ErrorLogPath) {
        Write-Host '--- Ultime 10 righe errors.log ---'
        Get-Content -LiteralPath $script:ErrorLogPath -Tail 10
    } else {
        Write-Host '[OK] Nessun error.log presente.' -ForegroundColor Green
    }
}

# ===========================================================================
# Action: Self-Test Suite (18 deterministic checks)
# ===========================================================================
function Invoke-SelfTest {
    $results = New-Object System.Collections.Generic.List[object]

    function Add-Test {
        param([string]$Name, [bool]$Passed, [string]$Detail = '')
        $results.Add([PSCustomObject]@{ Name = $Name; Passed = $Passed; Detail = $Detail })
        $tag = if ($Passed) { 'PASS' } else { 'FAIL' }
        $col = if ($Passed) { 'Green' } else { 'Red' }
        Write-Host ('[{0}] {1}{2}' -f $tag, $Name, $(if ($Detail) { ' - ' + $Detail } else { '' })) -ForegroundColor $col
    }

    $cfg = ConvertTo-NormalizedConfig -RawObj $null

    Add-Test 'T01_DefaultConfigCompleteness' ($cfg.Mode -eq 'cloak' -and $cfg.KillAt -eq 85 -and $cfg.HighConfidence -eq 65 -and $cfg.MaxTreeDepth -eq 8)

    $badCfg = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ Mode = 'invalid_mode' })
    Add-Test 'T02_InvalidModeFallback' ($badCfg.Mode -eq 'cloak')

    $modesOk = $true
    foreach ($m in @('cloak', 'total', 'strict', 'learn')) {
        $c = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ Mode = $m })
        if ($c.Mode -ne $m) { $modesOk = $false }
    }
    Add-Test 'T03_ValidModesAccepted' $modesOk

    Add-Test 'T04_CriticalProcessProtected' ((Test-IsCriticalProcess 'csrss.exe') -and (Test-IsCriticalProcess 'explorer.exe') -and -not (Test-IsCriticalProcess 'wscript.exe'))

    Add-Test 'T05_SafeParentDetection' ((Test-IsSafeParent 'explorer.exe') -and (Test-IsSafeParent 'WindowsTerminal.exe') -and -not (Test-IsSafeParent 'svchost.exe'))

    $sLow = Get-ConfidenceScore -ProcessName 'cmd.exe' -ImagePath 'C:\Windows\System32\cmd.exe' -ParentName 'explorer.exe' -SigStatus 'Valid' -Publisher 'Microsoft Windows' -WindowClass 'ConsoleWindowClass' -IsForeground $true -InWarmup $false -Config $cfg
    Add-Test 'T06_SignedExplorerShellLowScore' ($sLow.Score -lt $cfg.CloakAt) ('score=' + $sLow.Score)

    $sHigh = Get-ConfidenceScore -ProcessName 'wscript.exe' -ImagePath 'C:\Users\Test\AppData\Local\Temp\drop.exe' -ParentName 'svchost.exe' -SigStatus 'NotSigned' -Publisher '' -WindowClass 'ConsoleWindowClass' -IsForeground $false -InWarmup $false -Config $cfg
    Add-Test 'T07_UnsignedTempBackgroundHighScore' ($sHigh.Score -ge $cfg.KillAt) ('score=' + $sHigh.Score)

    $cfgAllow = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ AllowProcessNames = @('mytool.exe') })
    $sAllow = Get-ConfidenceScore -ProcessName 'mytool.exe' -ImagePath 'C:\Temp\mytool.exe' -ParentName 'svchost.exe' -SigStatus 'NotSigned' -Publisher '' -WindowClass 'ConsoleWindowClass' -IsForeground $false -InWarmup $false -Config $cfgAllow
    Add-Test 'T08_AllowlistProtectsProcess' ($sAllow.Protected -and $sAllow.Score -eq 0)

    $cfgLearn = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ Mode = 'learn' })
    Add-Test 'T09_LearnModeLogOnly' ((Resolve-ActionDecision -Score 99 -Protected $false -Config $cfgLearn) -eq 'log')

    Add-Test 'T10_CloakModeNoKill' ((Resolve-ActionDecision -Score 100 -Protected $false -Config $cfg) -eq 'cloak')

    $cfgTotal = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ Mode = 'total'; KillAt = 85 })
    Add-Test 'T11_TotalModeKillsAtThreshold' ((Resolve-ActionDecision -Score 85 -Protected $false -Config $cfgTotal) -eq 'kill')

    $cfgStrict = ConvertTo-NormalizedConfig -RawObj ([PSCustomObject]@{ Mode = 'strict' })
    $scCloak  = Get-ConfidenceScore -ProcessName 'powershell.exe' -ImagePath 'C:\Tools\x.exe' -ParentName 'svchost.exe' -SigStatus 'Valid' -Publisher 'Other' -WindowClass 'ConsoleWindowClass' -IsForeground $false -InWarmup $false -Config $cfg
    $scStrict = Get-ConfidenceScore -ProcessName 'powershell.exe' -ImagePath 'C:\Tools\x.exe' -ParentName 'svchost.exe' -SigStatus 'Valid' -Publisher 'Other' -WindowClass 'ConsoleWindowClass' -IsForeground $false -InWarmup $false -Config $cfgStrict
    Add-Test 'T12_StrictModeDelta' ($scStrict.Score -gt $scCloak.Score) ("cloak=$($scCloak.Score), strict=$($scStrict.Score)")

    $t0 = [DateTime]::UtcNow
    Add-Test 'T13_WarmupWindowLogic' ((Test-IsInWarmup -StartUtc $t0 -NowUtc $t0.AddSeconds(5) -WarmupSeconds 15) -and -not (Test-IsInWarmup -StartUtc $t0 -NowUtc $t0.AddSeconds(20) -WarmupSeconds 15))

    $cdMap = @{ '123:456' = $t0 }
    Add-Test 'T14_CooldownLogic' ((Test-IsInCooldown -CooldownMap $cdMap -Key '123:456' -NowUtc $t0.AddSeconds(10) -CooldownSeconds 30) -and -not (Test-IsInCooldown -CooldownMap $cdMap -Key '123:456' -NowUtc $t0.AddSeconds(35) -CooldownSeconds 30))

    Add-Test 'T15_PrivacyDefaultClipboardOff' ($cfg.ReadClipboard -eq $false)

    $k1 = Get-SigCacheKey -Path 'C:\A\b.exe' -Length 100 -LastWriteTicks 500
    $k2 = Get-SigCacheKey -Path 'c:\a\b.exe' -Length 100 -LastWriteTicks 500
    $k3 = Get-SigCacheKey -Path 'C:\A\b.exe' -Length 101 -LastWriteTicks 500
    Add-Test 'T16_SigCacheKeyStability' (($k1 -eq $k2) -and ($k1 -ne $k3))

    $tmpJson = Join-Path ([System.IO.Path]::GetTempPath()) ('fg_selftest_' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        Write-AtomicJson -Path $tmpJson -Data ([ordered]@{ Hello = 'Aegis'; Count = 18 })
        $readBack = Read-JsonSafe -Path $tmpJson
        Add-Test 'T17_AtomicJsonRoundTrip' ($null -ne $readBack -and $readBack.Hello -eq 'Aegis' -and [int]$readBack.Count -eq 18)
    } finally {
        if (Test-Path -LiteralPath $tmpJson) { Remove-Item -LiteralPath $tmpJson -Force }
    }

    $t18Ok = $false
    $t18Detail = ''
    try {
        Initialize-AegisEngine
        $tree = [FlashGuardAegis.NativeEngine]::GetProcessTree($PID, 8)
        $sha = [FlashGuardAegis.NativeEngine]::ComputeFileSha256($PSCommandPath)
        $t18Ok = ($tree.Length -ge 1 -and $tree.Length -le 8 -and ($sha.Length -eq 64))
        $t18Detail = 'depth=' + $tree.Length
    } catch {
        $t18Detail = $_.Exception.Message
    }
    Add-Test 'T18_NativeEngineTreeAndSha256' $t18Ok $t18Detail

    $passed = @($results | Where-Object { $_.Passed }).Count
    $total  = $results.Count
    Write-Host ''
    Write-Host ('RISULTATO SELFTEST: {0}/{1} superati.' -f $passed, $total) -ForegroundColor $(if ($passed -eq $total) { 'Green' } else { 'Red' })
    if ($passed -ne $total) {
        exit 1
    }
}

# ===========================================================================
# Entry Point Dispatch
# ===========================================================================
switch ($Action) {
    'daemon'    { Invoke-Daemon }
    'install'   { Invoke-Install }
    'uninstall' { Invoke-Uninstall }
    'arm'       { Set-ControlState -Armed $true;  Write-Host '[OK] FlashGuard ARMED.' -ForegroundColor Green }
    'disarm'    { Set-ControlState -Armed $false; Write-Host '[OK] FlashGuard DISARMED.' -ForegroundColor Yellow }
    'mode'      { Invoke-SetMode -NewMode $Value }
    'suppress'  { Invoke-Suppress -RuleTarget $Target }
    'restore'   { Invoke-Restore }
    'status'    { Invoke-Status }
    'dashboard' { Invoke-Dashboard }
    'report'    { Invoke-Report }
    'rootcause' { Invoke-RootCause }
    'diag'      { Invoke-Diag }
    'selftest'  { Invoke-SelfTest }
}
