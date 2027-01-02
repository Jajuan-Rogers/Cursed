#!/usr/bin/env python3
import errno
import fcntl
import os
import pty
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TIOCSWINSZ = getattr(termios, "TIOCSWINSZ", 0x80087467 if sys.platform == "darwin" else 0x5414)
TIOCGWINSZ = getattr(termios, "TIOCGWINSZ", 0x40087468 if sys.platform == "darwin" else 0x5413)

CHILD_LUA = r"""
local root = assert(os.getenv("CURSED_ROOT"), "CURSED_ROOT is not set")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Terminal = require("cursed.ffi.terminal")
local term, term_err = Terminal.new(0, 1)
if not term then
  io.stderr:write("TERMINAL_INIT_ERROR " .. tostring(term_err) .. "\n")
  os.exit(2)
end

local function out(s)
  local ok, err = term:write_all(s, #s)
  if not ok then
    io.stderr:write("WRITE_ERROR " .. tostring(err) .. "\n")
    os.exit(3)
  end
end

local function size_line(tag)
  local rows, cols, xpixel, ypixel = term:get_size()
  if not rows then
    out(tag .. "_ERROR " .. tostring(cols) .. "\n")
    os.exit(4)
  end
  out(string.format("%s %d %d %d %d\n", tag, rows, cols, xpixel, ypixel))
end

local ok, err = term:enter_raw_mode()
if not ok then
  out("RAW_ERROR " .. tostring(err) .. "\n")
  os.exit(5)
end

out("RAW\n")
size_line("SIZE")

local running = true
while running do
  local ev, a, b, c, d = term:poll_events(500)
  if ev == "resize" and type(a) == "number" then
    out(string.format("RESIZE %d %d %d %d\n", a, b, c or 0, d or 0))
  elseif ev == "input" then
    if a:find("q", 1, true) then
      running = false
    elseif a:find("s", 1, true) then
      size_line("SIZE")
    end
  elseif ev == nil and a ~= nil then
    out("ERR " .. tostring(a) .. "\n")
    running = false
  end
end

local exited, exit_err = term:exit_raw_mode()
if not exited then
  io.stderr:write("EXIT_ERROR " .. tostring(exit_err) .. "\n")
  os.exit(6)
end

out("RESTORED\n")
term:close()
os.exit(0)
"""


class PtyReader:
    def __init__(self, fd):
        self.fd = fd
        self.buf = bytearray()

    def read_until(self, marker, proc, timeout):
        deadline = time.monotonic() + timeout
        while marker not in self.buf:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise AssertionError(
                    f"timeout waiting for {marker!r}; buffer={bytes(self.buf)!r}; "
                    f"child_status={proc.poll()}"
                )
            ready, _, _ = select.select([self.fd], [], [], min(remaining, 0.1))
            if ready:
                try:
                    chunk = os.read(self.fd, 4096)
                except OSError as exc:
                    if exc.errno == errno.EIO:
                        chunk = b""
                    else:
                        raise
                if not chunk:
                    status = proc.poll()
                    if status is not None:
                        raise AssertionError(
                            f"child exited with {status} before {marker!r}; "
                            f"buffer={bytes(self.buf)!r}"
                        )
                    continue
                self.buf.extend(chunk)
            else:
                status = proc.poll()
                if status is not None and not self.buf:
                    raise AssertionError(
                        f"child exited with {status} before {marker!r}"
                    )
        end = self.buf.index(marker) + len(marker)
        data = bytes(self.buf[:end])
        del self.buf[:end]
        return data

    def read_matching_line(self, prefix, proc, timeout):
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise AssertionError(
                    f"timeout waiting for line starting {prefix!r}; "
                    f"buffer={bytes(self.buf)!r}"
                )
            line = self.read_until(b"\n", proc, remaining)
            if line.startswith(prefix):
                return line


def set_winsize(fd, rows, cols, xpixel=0, ypixel=0):
    fcntl.ioctl(
        fd,
        TIOCSWINSZ,
        struct.pack("HHHH", rows, cols, xpixel, ypixel),
    )


def get_winsize(fd):
    raw = fcntl.ioctl(fd, TIOCGWINSZ, b"\x00" * 8)
    return struct.unpack("HHHH", raw)


def cc_number(value):
    if isinstance(value, bytes):
        return value[0]
    return int(value)


def parse_dims(line, prefix):
    parts = line.strip().split()
    if len(parts) != 5 or parts[0] != prefix.encode():
        raise AssertionError(f"unexpected {prefix} line: {line!r}")
    return tuple(int(part) for part in parts[1:])


def run_test():
    master_fd, slave_fd = pty.openpty()
    script_path = None
    proc = None
    try:
        set_winsize(slave_fd, 24, 80, 800, 600)
        orig_attrs = termios.tcgetattr(slave_fd)

        fd, script_path = tempfile.mkstemp(
            prefix="cursed_pty_child_", suffix=".lua", text=True
        )
        with os.fdopen(fd, "w") as script:
            script.write(CHILD_LUA)

        env = dict(os.environ)
        env["CURSED_ROOT"] = str(ROOT)
        proc = subprocess.Popen(
            ["luajit", script_path],
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            cwd=str(ROOT),
            env=env,
            start_new_session=True,
            close_fds=True,
        )

        reader = PtyReader(master_fd)

        raw_marker = reader.read_until(b"RAW\n", proc, 10)
        if b"ERROR" in raw_marker:
            raise AssertionError(f"child startup failed: {raw_marker!r}")

        raw_attrs = termios.tcgetattr(slave_fd)
        if raw_attrs == orig_attrs:
            raise AssertionError("enter_raw_mode did not change termios")
        iflag, oflag, cflag, lflag, ispeed, ospeed, cc = raw_attrs
        raw_iflag_clear = (
            termios.IGNBRK
            | termios.BRKINT
            | termios.PARMRK
            | termios.ISTRIP
            | termios.INLCR
            | termios.IGNCR
            | termios.ICRNL
            | termios.IXON
        )
        if iflag & raw_iflag_clear:
            raise AssertionError(f"raw mode left iflag bits set: {iflag:#x}")
        if lflag & (termios.ECHO | termios.ICANON | termios.ISIG | termios.IEXTEN):
            raise AssertionError(f"raw mode left lflag bits set: {lflag:#x}")
        if oflag & termios.OPOST:
            raise AssertionError(f"raw mode left OPOST set: {oflag:#x}")
        if cflag & termios.CSIZE != termios.CS8 or cflag & termios.PARENB:
            raise AssertionError(f"raw mode cflag is not CS8/PARENB-clear: {cflag:#x}")
        if cc_number(cc[termios.VMIN]) != 1:
            raise AssertionError(
                f"raw mode VMIN is {cc_number(cc[termios.VMIN])}, expected 1"
            )
        if cc_number(cc[termios.VTIME]) != 0:
            raise AssertionError(
                f"raw mode VTIME is {cc_number(cc[termios.VTIME])}, expected 0"
            )

        size_line = reader.read_matching_line(b"SIZE ", proc, 5)
        size_dims = parse_dims(size_line, "SIZE")
        if size_dims != (24, 80, 800, 600):
            raise AssertionError(
                f"get_size() = {size_dims}, expected initial winsize (24, 80, 800, 600)"
            )
        expected_kernel = get_winsize(slave_fd)
        if size_dims != expected_kernel:
            raise AssertionError(
                f"get_size() = {size_dims}, TIOCGWINSZ = {expected_kernel}"
            )

        new_size = (42, 132, 1320, 840)
        set_winsize(slave_fd, *new_size)
        if get_winsize(slave_fd) != new_size:
            raise AssertionError("TIOCSWINSZ did not update PTY size")

        os.kill(proc.pid, signal.SIGWINCH)
        resize_line = reader.read_matching_line(b"RESIZE ", proc, 5)
        resize_dims = parse_dims(resize_line, "RESIZE")
        if resize_dims != new_size:
            raise AssertionError(
                f"poll_events resize = {resize_dims}, expected {new_size}"
            )

        os.write(master_fd, b"q")
        restored_marker = reader.read_until(b"RESTORED", proc, 5)
        if b"ERROR" in restored_marker:
            raise AssertionError(f"child restore failed: {restored_marker!r}")
        # Darwin can't finish the exit while terminal output is unread.
        reader.read_until(b"\n", proc, 5)

        proc.wait(timeout=5)
        if proc.returncode != 0:
            raise AssertionError(f"child exited with {proc.returncode}")
        proc = None

        # Darwin revokes the slave when its session leader exits.
        restored_attrs = termios.tcgetattr(master_fd)
        if restored_attrs != orig_attrs:
            raise AssertionError(
                "exit_raw_mode did not restore original termios\n"
                f"expected: {orig_attrs!r}\nactual:   {restored_attrs!r}"
            )
    finally:
        # Closing the master first releases a child blocked on unread output.
        os.close(master_fd)
        if proc is not None:
            proc.kill()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                pass
        if script_path is not None:
            try:
                os.unlink(script_path)
            except FileNotFoundError:
                pass
        os.close(slave_fd)


LAYER1_PRELUDE = r"""
local root = assert(os.getenv("CURSED_ROOT"), "CURSED_ROOT is not set")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local tui = require("cursed")
local function ready(g) g.print(1, 1, "READY") end
"""


def run_layer1(name, code, expected, sig=None, keys=None, message=None):
    """Runs a tui.run app on a PTY and checks its exit code and the restored state."""
    master_fd, slave_fd = pty.openpty()
    proc = None
    try:
        set_winsize(slave_fd, 24, 80)
        orig_attrs = termios.tcgetattr(master_fd)
        env = dict(os.environ, CURSED_ROOT=str(ROOT))
        proc = subprocess.Popen(
            ["luajit", "-e", LAYER1_PRELUDE + code],
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            cwd=str(ROOT),
            env=env,
            start_new_session=True,
            close_fds=True,
        )
        reader = PtyReader(master_fd)
        out = reader.read_until(b"READY", proc, 10)
        if termios.tcgetattr(master_fd)[3] & (termios.ECHO | termios.ICANON):
            raise AssertionError(f"{name}: the app does not run in raw mode")
        if sig is not None:
            os.kill(proc.pid, sig)
        if keys is not None:
            os.write(master_fd, keys)
        out += reader.read_until(b"\x1b[?1049l", proc, 10)
        # Darwin can't finish the exit while terminal output is unread.
        deadline = time.monotonic() + 10
        while proc.poll() is None:
            if time.monotonic() > deadline:
                raise AssertionError(f"{name}: the app did not exit")
            if select.select([master_fd], [], [], 0.05)[0]:
                reader.buf.extend(os.read(master_fd, 4096))
        while select.select([master_fd], [], [], 0.05)[0]:
            try:
                chunk = os.read(master_fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            reader.buf.extend(chunk)
        after = bytes(reader.buf)

        if proc.returncode != expected:
            raise AssertionError(
                f"{name}: exit code {proc.returncode}, expected {expected}; {after!r}"
            )
        if termios.tcgetattr(master_fd) != orig_attrs:
            raise AssertionError(f"{name}: termios was not restored")
        if out.rfind(b"\x1b[?25h") < out.rfind(b"\x1b[?25l"):
            raise AssertionError(f"{name}: the cursor is still hidden")
        if message is None and after:
            raise AssertionError(f"{name}: unexpected output {after!r}")
        if message is not None and (message not in after or b"\x1b" in after):
            raise AssertionError(f"{name}: bad error output {after!r}")
    finally:
        os.close(master_fd)
        if proc is not None and proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)
        os.close(slave_fd)


def run_layer1_without_tty():
    result = subprocess.run(
        ["luajit", "-e", LAYER1_PRELUDE + "tui.run({ draw = ready })"],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        cwd=str(ROOT),
        env=dict(os.environ, CURSED_ROOT=str(ROOT)),
        timeout=10,
    )
    if result.returncode != 1 or b"must be a terminal" not in result.stderr or result.stdout:
        raise AssertionError(f"no TTY: {result!r}")


def run_layer1_tests():
    app = "tui.run({ draw = ready })"
    run_layer1("SIGINT", app, 130, sig=signal.SIGINT)
    run_layer1("SIGTERM", app, 143, sig=signal.SIGTERM)
    run_layer1("Ctrl+C", app, 130, keys=b"\x03")
    run_layer1(
        "blocking poll",
        "tui.run({ auto_redraw = false, draw = ready })",
        143,
        sig=signal.SIGTERM,
    )
    run_layer1(
        "signal during sleep",
        "local n = 0; tui.run({ draw = ready, update = function()"
        " n = n + 1; if n == 2 then tui.sleep(60) end end })",
        143,
        sig=signal.SIGTERM,
    )
    run_layer1(
        "quit code",
        "tui.run({ draw = ready, keypressed = function() tui.quit(7) end })",
        7,
        keys=b"x",
    )
    run_layer1(
        "error",
        "tui.run({ draw = ready, keypressed = function()"
        ' error("boom \\27[31m\\27]0;title\\7 end") end })',
        1,
        keys=b"x",
        message=b"boom [31m]0;title end",
    )
    run_terminal_repl()
    run_layer1_without_tty()


TERMINAL_REPL_APP = r"""
local shell = tui.terminal({ cmd = "/bin/sh", args = { "-c", "echo pid=$$; exec cat" } })
local repl = tui.repl()
local screen, checked = shell:screen(), false
-- LuaJIT returns true instead of 0 when it is built with the Lua 5.2 extensions.
local function alive(pid)
  local status = os.execute("kill -0 " .. pid .. " 2>/dev/null")
  return status == 0 or status == true
end
tui.run({
  exit = false,
  update = function()
    shell:poll()
    local pid = screen:line_text(1):match("^pid=(%d+)$")
    if pid and not checked then
      checked = true
      PID = pid
      assert(alive(pid), "the child is not running")
      shell:write("pi\27]52;c;AAAA\7ng\n")
      repl:submit("6 * 7")
    end
  end,
  keypressed = function()
    assert(repl._lines[2] == "42", "REPL result")
    if MODE == "error" then error("boom") end
    tui.quit()
  end,
  draw = function(g)
    local top, bottom = g.split_v("*", 6)
    g.draw(shell, top)
    g.draw(repl, bottom)
    if checked and shell:screen():line_text(3) ~= "" then g.print(1, g.height, "READY") end
  end,
})
if shell:is_alive() or alive(PID) then os.exit(9) end
os.exit(MODE == "error" and 3 or 0)
"""


def run_terminal_repl():
    before = shm_segments()
    run_layer1("terminal and REPL", TERMINAL_REPL_APP, 0, keys=b"x")
    run_layer1("terminal and Lua error", 'MODE = "error"\n' + TERMINAL_REPL_APP, 3, keys=b"x")
    leaked = shm_segments() - before
    if leaked:
        raise AssertionError(f"terminal and REPL: leaked shm segments {sorted(leaked)}")


def shm_segments():
    shm = Path("/dev/shm")
    return {entry.name for entry in shm.glob("lt_*")} if shm.is_dir() else set()


# Answers the capability probe like a terminal with Kitty graphics and SHM support.
KGP_REPLY = b"\x1b_Gi=31;OK\x1b\\\x1b_Gi=32;OK\x1b\\\x1b[?62c"


def run_example(
    name, marker, keys=(), quit_key=b"q", expected=0, kgp=False, env=None, before_quit=None
):
    """Runs examples/<name>.lua on a PTY, sends keys, then quits it."""
    master_fd, slave_fd = pty.openpty()
    proc = None
    out = bytearray()

    def pump(timeout):
        if not select.select([master_fd], [], [], timeout)[0]:
            return
        try:
            out.extend(os.read(master_fd, 65536))
        except OSError as exc:
            if exc.errno != errno.EIO:
                raise
            time.sleep(timeout)

    def wait_for(done, what):
        deadline = time.monotonic() + 10
        while not done():
            if time.monotonic() > deadline or proc.poll() not in (None, expected):
                raise AssertionError(
                    f"{name}: no {what}; status={proc.poll()}; output={bytes(out[-2000:])!r}"
                )
            pump(0.05)

    try:
        set_winsize(slave_fd, 24, 80, 800, 480)
        orig_attrs = termios.tcgetattr(master_fd)
        before = shm_segments()
        proc = subprocess.Popen(
            ["luajit", f"examples/{name}.lua"],
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            cwd=str(ROOT),
            env=dict(os.environ, TERM="xterm-256color", **(env or {})),
            start_new_session=True,
            close_fds=True,
        )
        if kgp:
            wait_for(lambda: b"\x1b[c" in out, "capability probe")
            os.write(master_fd, KGP_REPLY)
        wait_for(lambda: marker in out, repr(marker))
        if kgp:
            wait_for(lambda: b"\x1b_G" in out.split(b"\x1b[?1049h", 1)[-1], "KGP image")

        for key, seen in keys:
            start = len(out)
            os.write(master_fd, key)
            if seen is not None:
                wait_for(lambda: seen in out[start:], repr(seen))
            deadline = time.monotonic() + 0.2
            while time.monotonic() < deadline:
                pump(0.05)
            if proc.poll() is not None:
                raise AssertionError(f"{name}: exited after {key!r}; {bytes(out[-2000:])!r}")

        if before_quit is not None:
            before_quit(proc)
        os.write(master_fd, quit_key)
        wait_for(lambda: proc.poll() is not None, "exit")
        # One read returns at most 4 KB of a PTY, less than a frame.
        while select.select([master_fd], [], [], 0.15)[0]:
            pump(0)

        if proc.returncode != expected:
            raise AssertionError(
                f"{name}: exit code {proc.returncode}, expected {expected}"
            )
        if b"traceback" in out or b"cursed: " in out:
            raise AssertionError(f"{name}: Lua error: {bytes(out[-2000:])!r}")
        if termios.tcgetattr(master_fd) != orig_attrs:
            raise AssertionError(f"{name}: termios was not restored")
        if b"\x1b[?1049l" not in out or out.rfind(b"\x1b[?25h") < out.rfind(b"\x1b[?25l"):
            raise AssertionError(f"{name}: the screen was not restored")
        if kgp and b"\x1b_Ga=d" not in out:
            raise AssertionError(f"{name}: KGP images were not deleted")
        leaked = shm_segments() - before
        if leaked:
            raise AssertionError(f"{name}: leaked shm segments {sorted(leaked)}")
    finally:
        os.close(master_fd)
        if proc is not None and proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)
        os.close(slave_fd)


def processes_with_env(entry):
    """Pids of the processes that have `entry` (NAME=value) in their environment."""
    found = []
    for proc_dir in Path("/proc").glob("[0-9]*"):
        try:
            if entry in (proc_dir / "environ").read_bytes().split(b"\0"):
                found.append(int(proc_dir.name))
        except OSError:
            pass
    return found


def run_showcase_test():
    # The shell of the terminal tab inherits the marker, which finds it if it survives.
    marker = f"smoke-{os.getpid()}"
    entry = f"CURSED_SMOKE={marker}".encode()

    def shell_is_visible(proc):
        # Without this, the stray check below could pass because it finds nothing at all.
        if Path("/proc").is_dir() and not set(processes_with_env(entry)) - {proc.pid}:
            raise AssertionError("widgets_showcase_demo: the shell was not found in /proc")

    keys = (
        (b"\x1bOQ", b"TREE-PANEL"),
        (b"\x1bOS", b"REPL-PANEL"),
        (b"print('ok'..'ay')\r", b"okay"),
        (b"\x1bOR", b"TERMINAL-PANEL"),
        (b"echo m$((6*7))m\r", b"m42m"),
        (b"\x1bOP", b"PIE-PANEL"),
        # "Extra" is drawn by the body of the dialog, not by its frame.
        (b"o", b"Extra"),
        (b"\x1b", b"PIE-PANEL"),
    )
    run_example(
        "widgets_showcase_demo",
        b"PIE-PANEL",
        keys=keys,
        quit_key=b"\x11",
        env={"SHELL": "/bin/sh", "CURSED_SMOKE": marker},
        before_quit=shell_is_visible,
    )
    stray = processes_with_env(entry)
    if stray:
        raise AssertionError(f"widgets_showcase_demo: stray child processes {stray}")


def run_example_tests():
    run_example("bouncing_box", "╔".encode())
    run_example("pong", b"\x1b[?1049h", keys=((b"w", None), (b"\x1b[B", None)))
    todo = (
        (b"\r", None),
        (b"n", b"New:"),
        (b"Milk", b"Milk"),
        (b"\r", None),
        (b"d", b"Delete"),
        (b"y", None),
        (b"\t", None),
        (b" ", None),
    )
    run_example("todo", b"Hide what is done", keys=todo)
    run_example(
        "raw_echo",
        b"Inspector",
        keys=((b"q", b"keypressed"), (b"\x1b", None)),
        quit_key=b"\x03",
        expected=130,
    )
    toggles = tuple((key, None) for key in (b"b", b"m", b"r", b"\x1b[<35;10;5M"))
    run_example("chart_demo", b"cmap:", keys=toggles)
    plots = tuple((key, None) for key in (b"p", b"p", b"p", b"p", b"m", b"b"))
    run_example("rich_charts_demo", b"Status", keys=plots)
    run_example("kgp_demo", b"hjkl/arrows:", keys=((b"l", None), (b"j", None)))
    run_example("kgp_demo", b"hjkl/arrows:", keys=((b"h", None),), kgp=True)
    views = tuple((key, None) for key in (b"j", b"j", b"b", b" ", b"l", b"\t"))
    run_example("dashboard_demo", b"Stats", keys=views)
    studio = tuple((key, None) for key in (b" ", b"2", b"b", b"3", b"x", b"1"))
    run_example("studio_demo", b"Telemetry", keys=studio)
    # Without a file argument the video demo draws a procedural animation.
    # The cell diff keeps the P of PLAY, so only the rest of PAUSE is written.
    run_example("video_demo", b"procedural", keys=((b" ", b"AUSE"), (b"h", None)))
    run_example("video_demo", b"procedural", quit_key=b"\x03", expected=130, kgp=True)


def main():
    run_test()
    run_layer1_tests()
    run_example_tests()
    run_showcase_test()
    print("[PASS] test_pty_term.py")
    return 0


if __name__ == "__main__":
    sys.exit(main())
