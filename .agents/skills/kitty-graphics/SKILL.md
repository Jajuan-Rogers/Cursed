---
name: kitty-graphics
description: Kitty Graphics Protocol (KGP) reference for image/video transmission (direct t=d vs POSIX SHM t=s), frame replacement (a=f), placement IDs, cleanup, and tmux passthrough. Load when editing KGP, SHM, video, or image rendering code.
---

# Kitty Graphics Protocol (KGP) Reference

## Escape Sequence Format
All KGP commands use APC sequences: `\x1b_G<key=value,...>;<payload>\x1b\\`

## Transmission Modes
1. **Direct Base64 (`t=d`) — default unless `caps.kgp_shm` probe succeeds:**
   - Base64-encode raw pixel data (`f=32` RGBA, `f=24` RGB, `f=100` PNG) into reusable scratch buffers (zero per-frame Lua string churn).
   - Chunk payload to **<= 4096 bytes** (multiples of 4 except final chunk).
   - First chunk carries metadata + `m=1`; continuations carry `m=1` (and `a=f` for frame updates); final chunk carries `m=0`.
2. **POSIX Shared Memory (`t=s`) — only when `caps.kgp_shm` probe confirms terminal readability:**
   - Unique name starting with `/` (`/lt_<pid>_<seq>`).
   - `shm_open(name, O_CREAT | O_RDWR | O_EXCL, 0600)` -> **`posix_fallocate`** (never bare `ftruncate`, to prevent `SIGBUS` when `/dev/shm` is full) -> `mmap` -> write pixels -> `munmap` + `close(fd)`. Fall back to direct mode on `ENOSPC`.
   - Base64-encode **only the SHM name** as payload; cap active SHM ring bytes and track `ffi.gc` fallback (shared finalizer, no per-`mmap` closures).

## Frame Updates, Placement & Cleanup
- **In-place frame replacement:** Use `a=f,r=1,X=1` (with `a=f` on continuation chunks) so animations replace frame 1 without leaking frame buffers.
- **Suppress responses in production:** `q=2` (use `q=1` only for capability probing).
- **Explicit IDs:** Key placements by `(image_id, placement_id)` (`i=<u32>,p=<u32>`). Position cursor with `\x1b[<row>;<col>H` and specify `c=<cols>,r=<rows>`.
- **Commit state post-write:** Only advance KGP tracking state after the write succeeds; emit an abort on retry after partial/broken uploads.
- **Cleanup:** Delete placement with `a=d,d=i,i=<id>,p=<pid>,q=2`; delete all with `a=d,d=A,q=2`.
- **Tmux passthrough:** If `$TMUX` is set, wrap in `\x1bPtmux;...\x1b\\` and double every `\x1b` inside the payload.

