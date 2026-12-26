# 🔰 FlashGuard (v7 "Obsidian")

**FlashGuard** is a portable, context-aware Windows PowerShell daemon designed to detect, evaluate, and terminate transient background console windows ("focus stealers") that flash on screen and interrupt your workflow.

Instead of relying on static blocklists, FlashGuard monitors process creation via **WMI/CIM events**, inspects your active desktop context via **Win32 APIs**, and learns process signatures over time. It can automatically suppress recurring console popups or disable the Windows Scheduled Tasks that trigger them.

---

## 🌟 The Problem & The Solution

| The Problem ("Focus Stealers") | The Solution (FlashGuard) |
| :--- | :--- |
| Hidden `cmd.exe` or `powershell.exe` windows flash for a fraction of a second. | Monitors console process creation in real time via `Win32_ProcessStartTrace`. |
| They steal keyboard focus and minimize fullscreen games, videos, or editors. | Checks if the process is relevant to what you are doing right now. |
| Usually caused by updaters, telemetry, or misconfigured scheduled tasks. | Terminates unwanted popups, learns their signatures, and can disable their source task. |


---

## 🛠️ Key Features

* 🧠 **Context-Aware Analysis:** Uses Win32 APIs (`user32.dll`) to inspect the foreground window title, active process, clipboard contents, and user idle time before taking action.
* 📊 **8-Gate Decision Engine (`G0–G7`):** Evaluates every process through sequential safety gates so system tools and interactive terminals are never killed by mistake.
* 🎓 **Signature Learning:** Normalizes command lines (replacing quoted strings and long numbers) and generates a 10-character MD5 signature tracking appearance count and median lifetime.
* 🛑 **Origin Suppression:** Scans Windows Scheduled Tasks for commands matching high-score signatures and disables them safely—saving their original state so they can be restored anytime.
* 🛡️ **Undo, Auto-Restore & Veto:** Every termination is logged in `kills.json`. You can restore the last killed process with one click and permanently protect (`veto`) its signature.
* 🚀 **Fully Portable:** Launchers run from any folder (even a USB drive). All state, logs, and configuration are stored persistently in `C:\ProgramData\FlashGuard`.

---

## 🔬 How It Works (Technical Details)

FlashGuard tracks specific console interpreters (`powershell.exe`, `pwsh.exe`, `cmd.exe`, `sdbinst.exe`, `wscript.exe`, `cscript.exe`) and checks whether they spawn a visible console host (`conhost.exe` or `OpenConsole.exe`).

### 1. Relevance Score (`0–100`)
Before killing a process, FlashGuard calculates how relevant it is to your current activity:
* **+45 pts** — Spawned directly by the foreground window's PID.
* **+25 pts** — Spawned by the same executable as the foreground application.
* **+12 pts per match (max +25)** — Keywords in the command line appear in the active window title or clipboard.
* **+15 pts** — User was active within the last 3 seconds.
* **-20 pts** — User has been idle for more than 60 seconds.

### 2. The 8 Decision Gates (`G0–G7`)
Every candidate process must pass through these gates in order (default behavior is **KEEP**):

| Gate | Check | Action |
| :--- | :--- | :--- |
| **G0** | Is it FlashGuard itself or a critical tool (`dism`, `sfc`, `chkdsk`, `msiexec`, `winget`, `robocopy`, `bcdedit`)? | **KEEP** |
| **G1** | Is the signature explicitly protected (`vetoed`) by the user? | **KEEP** |
| **G2** | Was it spawned by an interactive parent (e.g., `explorer`, `WindowsTerminal`, `Code`, `devenv`, or a windowed app)? | **KEEP** |
| **G3** | Did it spawn without creating a visible console window? | **KEEP** |
| **G4** | Is its relevance score ≥ `RelevanceKeep` (default `40`)? | **KEEP** |
| **G5** | Does its historical signature score ≥ `HighConfidence` (default `85`)? | **KILL** |
| **G6** | Does the process have child processes? | **KEEP** |
| **G7** | Applies the active mode: `total` kills it; `strict` kills only if score ≥ `KillAt` (`70`); `learn` never kills. | **KILL / KEEP** |

### 3. Operating Modes
* **`total` (default):** Terminates any visible non-interactive, non-relevant console process.
* **`strict`:** Terminates only signatures with a proven high suspicion score.
* **`learn`:** Observation-only mode—logs and scores processes without terminating them.

---

## 🚀 Quick Start (For Everyone)

### Requirements
* Windows 10 or Windows 11
* PowerShell 5.1+ (built into Windows)
* Administrator privileges (required to monitor events, terminate processes, and manage scheduled tasks)

### Installation
1. Download or clone this repository into any folder (even a USB drive).
2. Double-click **`1 - INSTALLA.cmd`** and confirm the UAC prompt.
3. FlashGuard installs a hidden scheduled task (`FlashGuard`), sets the default terminal to Console Host (backing up your previous setting), and starts with a **60-second warm-up** (observation only).

### One-Click Launchers (`.cmd`)

| File | What it does |
| :--- | :--- |
| `1 - INSTALLA.cmd` | Installs, configures Console Host, and starts the background daemon. |
| `2 - DASHBOARD.cmd` | Opens a live color-coded monitor of analyzed and terminated processes. |
| `3 - STATO.cmd` | Checks if the daemon is running, active mode, and context module status. |
| `4 - REPORT.cmd` | Lists all learned signatures with score, count, median lifetime, and ID. |
| `5 - ANNULLA ULTIMA.cmd` | Restores the last terminated process and permanently protects its signature. |
| `6 - RIMUOVI.cmd` | Stops the daemon, removes the scheduled task, and restores your original terminal settings. |

---

## 💻 Advanced CLI Commands

You can also invoke `flashguard.ps1` directly from PowerShell:

```powershell
# Switch operating mode (total | strict | learn)
.\flashguard.ps1 mode strict

# Protect or mark a specific signature using the ID from `report`
.\flashguard.ps1 veto -Id <SIGNATURE_ID>
.\flashguard.ps1 promote -Id <SIGNATURE_ID>

# Find and disable (or re-enable) scheduled tasks causing popups
.\flashguard.ps1 suppress
.\flashguard.ps1 unsuppress

# Restore all killed processes
.\flashguard.ps1 restore -All

# Diagnostics & testing
.\flashguard.ps1 doctor
.\flashguard.ps1 selftest
.\flashguard.ps1 explain -Pattern "cmd /c example"
.\flashguard.ps1 simulate -Pattern "cmd /c example" -Window
```

---

## ⚙️ Configuration & Data Paths

All persistent files are stored in **`C:\ProgramData\FlashGuard`**:
* **`config.json`** — Editable settings (`Mode`, `WarmupSeconds`, `KillAt`, `MaxKillsTick`, `CooldownSeconds`, `HighConfidence`, `RelevanceKeep`, `AutoRestore`, `IdleSeconds`). Changes apply automatically within a minute.
* **`profile.json`** — Learned signatures and states (`suspect`, `proven`, `vetoed`).
* **`kills.json`** — History of terminated processes used by `undo` and `restore`.
* **`state.json`** — Backup of original Windows Terminal delegation settings and suppressed tasks.
* **`logs\guard.log` & `journal.jsonl`** — Runtime logs and structured event history.

---

## ⚠️ Limitations & Notes

* **Brief Flash (~250ms):** Because FlashGuard terminates processes *after* creation, a popup may still appear for a fraction of a second. Run `suppress` to disable the originating scheduled task and remove it completely.
* **Minimized / Tray Apps:** A GUI app running minimized in the system tray has no visible window when spawning a console, so FlashGuard may treat it as a background service. Use `5 - ANNULLA ULTIMA.cmd` or `veto -Id <ID>` to whitelist it permanently.
* **Privacy:** Local logs (`guard.log`, `journal.jsonl`) contain command lines and file paths. Remove personal paths before sharing logs publicly.

---

## 📜 Disclaimer & Active Maintenance

* **Use at Your Own Risk:** This software is provided **"as is"**, without warranty of any kind. FlashGuard terminates processes and modifies Windows Scheduled Tasks/terminal delegation settings; **the author assumes no responsibility or liability** for any accidental data loss, interrupted applications, system instability, or other damages resulting from its use.
* **Ongoing Improvements:** This project is actively maintained—I am committed to fixing bugs, refining detection accuracy, and continuously improving the system. If you encounter an issue or false positive, please open an issue on GitHub with relevant details (remember to remove personal file paths from any logs before sharing).
