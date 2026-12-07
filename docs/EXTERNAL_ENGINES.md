# External Engines & Sandbox Confinement

## 1. Dual-Ring SPSC IPC & Watchdog (`provider.vala`, `spsc-ipc.vala`)

`ExternalSpscProvider` isolates external worker processes (`llama-server`, `colibri-worker`, `airllm-worker`, `ds4-worker`, `unsloth-worker`) using two lock-free shared memory rings:
- **Request Ring (`--spsc-req-shm`)**: Valinor -> Worker
- **Response Ring (`--spsc-resp-shm`)**: Worker -> Valinor, monitored via `eventfd` (`g_unix_fd_add_full`) + `GLib.Cancellable`.

Each worker is supervised by `Sulimo.WorkerWatchdog`:
- **`pidfd_open()`**: Detects immediate process exit or `SIGKILL` crash and reaps the zombie via `waitpid(WNOHANG)`.
- **10-Second Heartbeat**: Monitors `SulimoSpscHeader.heartbeat_ns` (`CLOCK_MONOTONIC`); if a worker hangs (e.g., Python GIL or GPU driver deadlock), the watchdog sends `SIGKILL`, reaps the process, and unlinks `/dev/shm` segments.

---

## 2. Snapcraft & Flatpak Sandbox Behavior

- **Snapcraft (`core26`, `strict` confinement)**:
  - `SpscChannel.create()` automatically prefixes `/dev/shm` names with `/snap.<SNAP_INSTANCE_NAME>.` to comply with Snap AppArmor rules.
  - Model discovery checks `SNAP_REAL_HOME` in addition to `HOME` so `~/Models` and `~/.cache/huggingface/hub` are found automatically.
  - `sulimo-opt` falls back to `$SNAP/usr/bin/sulimo-opt`.
- **Flatpak (`org.gnome.Platform` `'50'`)**:
  - Uses `--env=GSETTINGS_BACKEND=dconf`, `--talk-name=ca.desrt.dconf`, `--filesystem=xdg-run/dconf`, `--device=dri`, and `--share=ipc`.
  - `sulimo-opt` falls back to `/app/bin/sulimo-opt`.
  - When `seccomp` blocks `io_uring_setup()`, Sulimo transparently falls back to `preadv2()` + `POSIX_FADV_DONTNEED`.
