# 🔰 FlashGuard (v8.0 "Aegis")

**FlashGuard v8.0 "Aegis"** is a single-source, context-aware Windows PowerShell daemon with an embedded **native C# 5.0 Win32 engine** built to intercept, cloak, evaluate, and suppress unwanted background console windows ("focus stealers") *before* they flash on screen and interrupt your workflow.

Instead of relying on static blocklists or killing processes after they already stole focus, **Aegis** hooks window events directly via `SetWinEventHook`, hides candidate consoles in **under 15ms** using **Cloak-First** suppression, inspects 8 levels of process ancestry and PEB x64 command lines, and learns verified **SHA-256** signatures over time—all without needing external dependencies or installing third-party runtimes.

---

## 🌟 The Problem & The Solution

| The Problem ("Focus Stealers") | The Solution (FlashGuard v8.0 "Aegis") |
| :--- | :--- |
| Hidden `cmd.exe`, `powershell.exe`, or script windows flash for a fraction of a second. | Intercepts console window events natively via `SetWinEventHook` in **sub-15ms**. |
| They steal keyboard focus and minimize fullscreen games, videos, or editors. | **Cloak-First** (`ShowWindowAsync`) hides the window immediately while evaluating it. |
| Usually triggered by updaters, telemetry, or misconfigured Scheduled Tasks. | Evaluates full 8-level ancestry, learns SHA-256 signatures, and suppresses the root cause. |
| Over-aggressive blockers kill legitimate developer shells or system tools. | Runs every event through an **8-gate safety pipeline (`G0–G7`)** plus instant `uncloak` recovery. |

---

## 🛠️ Key Features

- ⚡ **Sub-15ms Native Interception:** Embeds a compiled C# 5.0 Win32 engine using `SetWinEventHook` directly inside a single `flashguard.ps1` script—no separate DLLs or installers required.
- 🫥 **Cloak-First Technology (`ShowWindowAsync`):** Hides suspicious console windows *before* they can visibly flash, evaluates them safely in the background, and immediately reveals (`uncloaks`) legitimate ones.
- 🌳 **8-Level Process Ancestry Tracking:** Walks up to 8 parent process levels using `CreateToolhelp32Snapshot` so spawned consoles launched through intermediate wrappers are traced accurately.
- 🔬 **PEB x64 Command-Line Inspection:** Reads process command lines directly from the 64-bit Process Environment Block (PEB), catching ultra-short-lived processes before WMI can race and miss them.
- 🧠 **Context-Aware Relevance Engine:** Checks the foreground window PID, active executable, window title, clipboard context, and user idle state before suppressing anything.
- 🔐 **SHA-256 Signature Learning:** Normalizes command lines and hashes them with **SHA-256** to track recurring offenders reliably with occurrence counts, lifetime patterns, and protection states.
- 🛡️ **8-Gate Decision Pipeline (`G0–G7`):** Evaluates criticality, user protection rules, interactivity, relevance, ancestry, and active mode sequentially before taking action.
- 🔎 **Root-Cause Hunter & `blame`:** Correlates offenders with Windows event logs and Scheduled Tasks so you can identify *why* a popup keeps firing and suppress it at the source.
- ↩️ **Manual Override (`uncloak` & `undo`):** Instantly reveal cloaked windows with `uncloak`, restore the last terminated process with `undo`, and permanently protect signatures you want to keep.
- 🔥 **Atomic Hot-Reload Configuration:** Edit `config.json` on the fly—changes apply atomically without restarting the background daemon.

---

## 🔄 How It Works (Architecture & Technical Details)

```mermaid
flowchart LR
    A["SetWinEventHook"] --> B["Cloak-First Hide"]
    B --> C["PEB x64 and 8-Level Ancestry"]
    C --> D{"Gates G0-G7"}
    D -->|KEEP| E["Uncloak Window"]
    D -->|KILL| F["Terminate and Log"]
    D -->|CLOAK| G["Keep Hidden"]
```

### 1. Native Win32 Interception & Cloak-First Pipeline
When a console window appears, the embedded C# engine catches it through `SetWinEventHook` and evaluates it using **Cloak-First** logic (`ShowWindowAsync`):

1. **Instant Cloak (< 15ms):** Suppresses visual flashing immediately before the frame steals focus.
2. **Deep Inspection:** Reads the exact command line via **PEB x64** and resolves up to **8 ancestor processes** via `CreateToolhelp32Snapshot`.
3. **Context & Hashing:** Calculates the foreground relevance score and computes the normalized **SHA-256** signature.
4. **Gate Evaluation (`G0–G7`):** Decides whether to **KEEP** (and uncloak right away), **CLOAK** (keep hidden), or **KILL** (terminate and record).

### 2. Relevance Score (`0–100`)
Before suppressing a process, Aegis measures how closely it relates to what you are actively doing:

| Signal | Points | Description |
| :--- | :---: | :--- |
| **Foreground PID Match** | **+45** | Spawned directly by the window currently in focus. |
| **Executable Match** | **+25** | Spawned by the same application as your foreground window. |
| **Keyword Token Hit** | **+12 each** | Command-line tokens matching your active window title or clipboard. |
| **Recent User Activity** | **+15** | User input detected within the last few seconds. |
| **Extended Idle** | **-20** | User has been idle long enough that background popups are likely unattended. |

### 3. The 8 Decision Gates (`G0–G7`)
Every candidate process passes through these gates sequentially (**KEEP** is always the safe fallback):

| Gate | Evaluation | Outcome |
| :--- | :--- | :--- |
| **G0** | Is it FlashGuard itself or a critical Windows system tool (e.g., `dism`, `sfc`, `chkdsk`, `msiexec`, `winget`, `robocopy`, `bcdedit`)? | **KEEP** |
| **G1** | Is this **SHA-256** signature explicitly protected (`vetoed`) by the user? | **KEEP** |
| **G2** | Does the 8-level ancestry chain trace back to an interactive user parent (e.g., `explorer.exe`, `WindowsTerminal.exe`, `Code.exe`, `devenv.exe`)? | **KEEP** |
| **G3** | Does the process have no visible window to suppress? | **KEEP** |
| **G4** | Is its relevance score `>= RelevanceKeep`? | **KEEP** |
| **G5** | Does its learned historical signature meet high-confidence suppression thresholds? | **CLOAK / KILL** |
| **G6** | Does the process own active child processes? | **KEEP** |
| **G7** | Applies the active operating mode (`cloak`, `total`, `strict`, or `learn`). | **CLOAK / KILL / KEEP** |

### 4. Operating Modes

| Mode | Behavior | Best For |
| :--- | :--- | :--- |
| **`cloak`** | Hides unwanted windows without killing the underlying process. | Safest daily protection—zero broken background updaters. |
| **`total`** | Aggressively suppresses non-interactive, non-relevant console popups. | Fullscreen gaming, streaming, and zero-interruption sessions. |
| **`strict`** | Suppresses only signatures meeting the configured `KillAt` score threshold. | Fine-tuned production workstations. |
| **`learn`** | Observation only—logs, hashes, and scores events without intervening. | First-time auditing before enabling enforcement. |

---

## 🚀 Quick Start

### Requirements
- **OS:** Windows 10 or Windows 11 (x64)
- **Runtime:** Windows PowerShell 5.1+ (built into Windows)
- **Permissions:** Administrator privileges (required for global hooks, process inspection, termination, and Scheduled Task management)

### Installation
1. Download or clone this repository into any folder (portable—even a USB drive works).
2. Double-click **`1 - INSTALLA.cmd`** and approve the UAC prompt.
3. FlashGuard deploys its background daemon, runs an initial warm-up phase (`WarmupSeconds`) to observe activity safely, and starts protecting your desktop automatically.

### One-Click Launchers (`.cmd`)

| Launcher | Action |
| :--- | :--- |
| **`1 - INSTALLA.cmd`** | Elevates and runs `flashguard.ps1 arm` to install and start the daemon. |
| **`2 - DASHBOARD.cmd`** | Elevates and runs `flashguard.ps1 live -Apply` to open the real-time monitor. |
| **`3 - STATO.cmd`** | Runs `flashguard.ps1 status` to inspect daemon health and active mode. |
| **`4 - REPORT.cmd`** | Runs `flashguard.ps1 report` to list learned SHA-256 signatures and scores. |
| **`5 - ANNULLA ULTIMA.cmd`** | Runs `flashguard.ps1 undo` to restore the last suppressed process and protect it. |

> [!TIP]
> All `.cmd` launchers automatically detect missing files, handle folder paths containing spaces, and safely trigger UAC elevation when needed. To uninstall or pause protection, run `.\flashguard.ps1 disarm` from an elevated PowerShell prompt.

---

## 💻 CLI Command Reference

Run `flashguard.ps1` directly from PowerShell for full control:

```powershell
# Lifecycle & live monitoring
.\flashguard.ps1 arm
.\flashguard.ps1 disarm
.\flashguard.ps1 daemon
.\flashguard.ps1 live -Apply
.\flashguard.ps1 status

# Switching modes (cloak | total | strict | learn)
.\flashguard.ps1 mode cloak
.\flashguard.ps1 mode strict
.\flashguard.ps1 mode learn

# Discovery, reporting & root-cause hunting
.\flashguard.ps1 discover
.\flashguard.ps1 report
.\flashguard.ps1 blame
.\flashguard.ps1 suppress
.\flashguard.ps1 unsuppress

# Recovery & overrides
.\flashguard.ps1 uncloak
.\flashguard.ps1 undo
.\flashguard.ps1 restore

# Diagnostics & self-testing
.\flashguard.ps1 doctor
.\flashguard.ps1 selftest
```

| Command | Purpose |
| :--- | :--- |
| `arm` / `disarm` | Installs and activates, or cleanly stops and removes, the background daemon. |
| `daemon` | Starts the background monitoring loop directly. |
| `live -Apply` | Opens the live event feed showing real-time scores, decisions, and actions. |
| `mode <name>` | Changes the active mode (`cloak`, `total`, `strict`, or `learn`). |
| `discover` | Runs a passive discovery scan to profile popup sources. |
| `report` | Displays learned signatures, counts, states, and confidence scores. |
| `blame` | Correlates offending console launches with Windows event logs. |
| `suppress` / `unsuppress` | Disables or restores originating Scheduled Tasks via the Root-Cause Hunter. |
| `uncloak` | Manual safety override—immediately reveals windows hidden by Cloak-First. |
| `undo` / `restore` | Restores terminated processes and marks false positives as protected. |
| `doctor` / `selftest` | Runs environment diagnostics and internal decision-gate tests. |

---

## ⚙️ Configuration & Data Paths

All persistent state, configuration, and logs live in **`C:\ProgramData\FlashGuard`**:

| Path | Description |
| :--- | :--- |
| **`config.json`** | Core configuration (`Mode`, `WarmupSeconds`, `KillAt`, `RelevanceKeep`, etc.). Uses **atomic hot-reload**—edits apply automatically with no restart required. |
| **`profile.json`** | Learned **SHA-256** process signatures, hit counts, and states. |
| **`kills.json`** | History of terminated processes used by `undo` and `restore`. |
| **`state.json`** | Saved backup state for clean restoration on `disarm` or `unsuppress`. |
| **`logs\`** | Runtime logs and event correlation records. |

> [!NOTE]
> Because `config.json` is watched and reloaded atomically, you can adjust thresholds like `KillAt`, `WarmupSeconds`, or `RelevanceKeep` in any text editor without interrupting the running daemon.

---

## 🛡️ Antivirus & False Positive Notice

> [!WARNING]
> **Earlier release (`v7 "Obsidian"`) may trigger antivirus alerts or get blocked.**
> Because `v7` uses an aggressive post-launch termination strategy alongside automated Scheduled Task and registry delegation changes, Windows Security and third-party antivirus scanners frequently flag it heuristically as suspicious behavior.

Even in **`v8.0 "Aegis"`**, native Win32 techniques such as `SetWinEventHook`, `CreateToolhelp32Snapshot`, and PEB x64 inspection are occasionally flagged by overly strict heuristic scanners despite being completely legitimate system APIs.

If you encounter a warning:
1. Review the alert in **Windows Security → Protection history** to verify it is a heuristic flag rather than an unknown modification.
2. Inspect `flashguard.ps1` directly—the entire engine is plain-text, single-source PowerShell and C# with zero obfuscation.
3. Add a folder exclusion only if you have audited the source and downloaded it from this official repository.

---

## ⚠️ Limitations & Privacy

- **Admin Privileges Required:** Global window hooks, PEB inspection across processes, and Scheduled Task suppression require elevation on Windows 10/11.
- **Hidden / Tray Applications:** Apps running minimized in the system tray may occasionally appear non-interactive when spawning a helper console. Use **`uncloak`** or **`5 - ANNULLA ULTIMA.cmd`** to recover and protect them immediately.
- **Local Logs Contain Command Lines:** Log files inside `C:\ProgramData\FlashGuard` store local executable paths and command-line arguments. Review and scrub personal paths before sharing logs in issues or pull requests.

---

## 🏷️ Why v7 and v8? (Version History)

If you are wondering why the public releases start at **`v7`** and **`v8`** instead of `v1.0`:

Versions **`v1` through `v6`** *did* exist during development, but they were all **internal test builds and early prototypes**. None of them met the stability, accuracy, or safety standards required for a real public release—they suffered from too many false positives, slow polling loops, or incomplete recovery options. Rather than releasing half-baked builds, they were kept out of public view, and **`v7 "Obsidian"`** became the first release worth shipping, followed by the complete architectural rewrite in **`v8.0 "Aegis"`**.

---

## ⚔️ Version Comparison: v7 "Obsidian" vs v8.0 "Aegis"

| Feature | v7 "Obsidian" (Legacy) | v8.0 "Aegis" (Current) |
| :--- | :--- | :--- |
| **Core Engine** | PowerShell 5.1 + WMI/CIM + small P/Invoke helper | Single-source PowerShell 5.1 + embedded **native C# 5.0 Win32 engine** |
| **Event Detection** | WMI/CIM (`Win32_ProcessStartTrace`) | Native **`SetWinEventHook`** (**sub-15ms** interception) |
| **Suppression Strategy** | Kill-first (visible flash of ~250ms before termination) | **Cloak-First** (`ShowWindowAsync` hides windows *before* they flash) |
| **Command-Line Inspection** | WMI `Win32_Process.CommandLine` (can miss rapid exits) | Direct **PEB x64** command-line inspection |
| **Process Ancestry** | Single immediate parent check (1 level) | **8-level ancestry tree** via `CreateToolhelp32Snapshot` |
| **Signature Hashing** | 10-character **MD5** hash | **SHA-256** signature hashing & verification |
| **Operating Modes** | `total`, `strict`, `learn` | **`cloak`**, `total`, `strict`, `learn` |
| **Manual Window Recovery** | Process restore only (`undo` / `restore`) | Adds **`uncloak`** instant manual reveal + `undo` / `restore` |
| **Root-Cause Diagnostics** | Scheduled Task scanning (`suppress`) | **Root-Cause Hunter** + **`blame`** event log correlation |
| **Config Reloading** | Periodic polling reload | **Atomic hot-reload** without restarting the daemon |
| **Antivirus Sensitivity** | **Higher** (more aggressive kill/task behavior often blocked) | **Cleaner native design** (heuristic flags still possible due to Win32 hooks) |
| **Recommended For** | Legacy reference or testing | **Daily use — faster, safer, smarter, and far more reliable** |

---

<p align="center">
  Built for a distraction-free Windows desktop.
</p>
