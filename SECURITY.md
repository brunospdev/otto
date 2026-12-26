# Security Policy

## Security Model

Otto is designed as a minimal, local-only macOS menu bar utility with strict safety boundaries:

- **Zero network access & zero telemetry:** Otto never opens network sockets, never phones home, and stores only your ignored-app list and notification toggle in local `UserDefaults`.
- **Zero shell execution:** Production code (`Sources/OttoCore` and `Sources/Otto`) never spawns `/bin/sh`, `Process`, `NSTask`, `posix_spawn`, or `system()`. All process inspection uses direct Darwin `<libproc.h>` syscalls (`proc_listpids`, `proc_pidinfo`, `proc_pidpath`) and all termination uses `Darwin.kill()`.
- **Current-user isolation (`uid == getuid()`):** Otto never requests root/sudo privileges and ignores processes owned by `root` or other users.
- **Immutable system protection:** Paths under `/System/`, `/usr/`, `/bin/`, `/sbin/`, `/Library/Apple/`, `/private/var/db/`, and Otto itself are canonicalized against `..` traversal and permanently excluded from detection and termination.
- **TOCTOU / PID-reuse protection:** Before sending `SIGTERM` and again before escalating to `SIGKILL` after the 1.2s grace period, `ProcessTerminator` re-queries `PROC_PIDTBSDINFO` and `proc_pidpath` to confirm the target PID still belongs to `getuid()`, still has the exact `pbi_start_tvsec` birth timestamp, and is not an immutable system binary.
- **Bounded C-string decoding:** Kernel `proc_bsdinfo` fixed-length C char arrays (`pbi_name`, `pbi_comm`) are decoded via bounded byte slices (`prefix(while: { $0 != 0 })`), preventing out-of-bounds stack reads.
- **Hardened Runtime:** Packaged `.app` bundles are signed with `codesign --options runtime`.

## Reporting a Vulnerability

If you discover a security issue in Otto, please open a private security advisory on GitHub (`Security` -> `Advisories` -> `Report a vulnerability`) rather than a public issue.
