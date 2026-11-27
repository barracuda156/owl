# Remote runtime harness (test Mac over ssh)

Runs owl and Wayland clients on a real Mac from the dev box, drives
input and captures windows without anyone at the screen.

Dev box:

    tests/mini/sync-to-mini [HOST]    # mirror working tree + harness (default host: mini)

Test Mac (`~/owl-dev/tests/mini/…`):

| script | does |
|---|---|
| `owl-build [reconfigure]` | native incremental build into `~/owl-dev/build` |
| `build-clients` | builds `tests/clients/*.c` and `qc` into `~/owl-dev/cbuild` |
| `owl-start` / `owl-stop` | (re)start owl in the console session; log `/tmp/owl-run/owl.log` |
| `asuser CMD` | run a client as the console user against owl's socket |
| `inses CMD` | run CMD inside the Aqua session (WindowServer access) |
| `q …` | `qc`: list/wait for windows, capture, synthesize mouse/keys, gamma readback |
| `t-seat` | seat-probe scenario: enter/leave pairing, multiple wl_pointer/wl_keyboard |
| `t-deco` | which windows get owl's native title bar (GTK 3/4 header bar and plain, foot, a minimal client) |
| `trace-deco NAME CMD…` | run a client under WAYLAND_DEBUG and print its decoration and window-geometry requests |

Notes:

- A plain ssh session has no WindowServer connection; everything that
  touches it goes through `inses` (`launchctl bsexec <loginwindow>` +
  `sudo -u <console user>`). Needs passwordless sudo.
- `ibtool` is Intel-only on PPC; `owl-build` reuses the installed
  port's compiled nibs.
- `q shot` captures only what it is told to (owner's windows, a window
  id, a rect); the full screen only with an explicit `screen`.
- Synthetic input moves the real pointer: the Mac is not usable by a
  person while a scenario runs.
