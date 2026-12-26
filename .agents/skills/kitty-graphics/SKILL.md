
---

### 3. `.agents/skills/kitty-graphics/SKILL.md`
```markdown
---
name: kitty-graphics
description: Exact protocol specification for Kitty Graphics Protocol (KGP) image transmission, shared memory, placement, and cleanup.
triggers:
  - kgp
  - kitty
  - image
  - shm
  - graphics
---

# Kitty Graphics Protocol (KGP) Reference

## Escape Sequence Format
All KGP commands use APC sequences:
`\x1b_G<key=value,...>;<payload>\x1b\\`

## Transmission Modes
1. **Direct Base64 (`t=d`) — fallback / small images:**
   - Base64-encode raw pixel data (`f=32` for RGBA, `f=24` for RGB, or `f=100` for PNG).
   - Split payload into **<= 4096-byte chunks** (must be multiples of 4, except the final chunk).
   - First chunk carries metadata + `m=1`; intermediate chunks carry only `m=1`; final chunk carries `m=0`.
   - Example: `\x1b_Ga=T,f=32,s=<w>,v=<h>,i=<id>,m=1;<chunk1>\x1b\\` ... `\x1b_Gm=0;<last_chunk>\x1b\\`

2. **POSIX Shared Memory (`t=s`) — preferred for high-FPS / large images:**
   - Create a unique name starting with `/` (e.g., `/luatui_kgp_<pid>_<seq>`).
   - `shm_open(name, O_CREAT | O_RDWR | O_EXCL, 0600)` -> `ftruncate(fd, size)` -> `mmap` -> write pixels -> `munmap` + `close(fd)`.
   - Base64-encode **only the shared memory name** as the payload.
   - Example: `\x1b_Ga=T,f=32,t=s,s=<w>,v=<h>,S=<byte_size>,i=<id>,q=2;<base64(name)>\x1b\\`
   - Kitty unlinks the shared memory object after reading it.

## Placement, Z-Index & Cleanup
- **Suppress terminal responses** in production rendering with `q=2` (suppresses both OK and error responses so they don't pollute stdin). Use `q=1` only when probing KGP support.
- **Explicit IDs:** Always assign an image ID (`i=<uint32>`) and placement ID (`p=<uint32>`) so images can be moved or deleted cleanly on resize/redraw.
- **Cursor positioning:** Move cursor to `(row, col)` with `\x1b[<row>;<col>H` before emitting `a=p` (or `a=T`), and specify cell bounds with `c=<cols>,r=<rows>`.
- **Delete on resize / unmount:**
  - Delete specific placement: `\x1b_Ga=d,d=i,i=<id>,p=<pid>,q=2;\x1b\\`
  - Delete all images on screen: `\x1b_Ga=d,d=A,q=2;\x1b\\`
- **Tmux passthrough:** If `$TMUX` is set, wrap the APC sequence in `\x1bPtmux;...\x1b\\` and double every `\x1b` inside the payload.

