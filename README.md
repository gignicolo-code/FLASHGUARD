# FLASHGUARD
FlashGuard is a context-aware PowerShell daemon designed to detect, score, and stop transient background console windows ("focus stealers"). It monitors process creation via WMI/CIM, checks foreground context via Win32 APIs, and learns signatures to suppress popups or disable their originating scheduled tasks.
