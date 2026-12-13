#!/usr/bin/env python3
"""nexus-simplex-keyfeed.py — the sealed pipe: KeePassXC → SimpleX core, nothing in between.
Designed by HackenStacks · coded by Claude with HackenStacks · hackenstacks@protonmail.com
Copyright (C) 2026 HackenStacks · SPDX-License-Identifier: AGPL-3.0-only (see LICENSE and NOTICE)

Run by nexus-simplex-cli.sh, not by hand. The database key is fetched by SX_KEY_CMD into a pipe only
this process holds, then typed straight into the CLI's own private terminal (a pty only this process and
the CLI hold). The key never enters tmux (no buffer, no send-keys), never appears on screen, in any
process's command line, in the environment or on disk.

Before the key moves, a quiet check: nobody else may hold the terminal the master password is typed on,
nobody else may hold the CLI's terminal, and nobody may be tracing us or the CLI. Anything found → the key
is not sent, the CLI is stopped, the finding is shown. Nothing else on the machine is touched.

Modes:
  run           the core, as the tmux pane's program: key → CLI on a private pty → key typed at its
                prompt → terminal relayed; detaches the tmux client once the core is up (or failed)
  create NAME   first time: create the profile (no key involved)
  encrypt       first time: maintenance mode → /db encrypt <key> → ok → quit (CLI output never shown)

Environment, set by the wrapper (no secrets in any of it):
  SX_CORE_CMD   shell command that runs the CLI (inside the Flatpak sandbox)
  SX_KEY_CMD    shell command that prints the key on stdout (prompts go to the terminal)
  SX_SESSION    tmux session name (run mode: used to detach the client)
"""
import fcntl
import os
import re
import select
import signal
import struct
import subprocess
import sys
import termios
import time
import tty

KEY_PROMPT = re.compile(rb"Enter database encryption key")
CORE_UP = re.compile(rb"Current user:")
ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[()][0-9A-Za-z]|\x1b[=>]")
MIN_KEY = 20
QUIET = 0.8          # seconds of silence after a prompt before typing (the CLI drops early input)


# ── output (works in raw mode too) ────────────────────────────────────────────────────────────────────────
def say(sym, msg):
    os.write(2, f"{sym} {msg}\r\n".encode())


def fail(msg, code=1):
    say("✗", msg)
    raise SystemExit(code)


# ── who holds what ────────────────────────────────────────────────────────────────────────────────────────
def _stat(pid):
    """(ppid, session id) from /proc/<pid>/stat, or None."""
    try:
        with open(f"/proc/{pid}/stat", "rb") as f:
            rest = f.read().rsplit(b")", 1)[1].split()
        return int(rest[1]), int(rest[3])
    except (OSError, ValueError, IndexError):
        return None


def _comm(pid):
    try:
        with open(f"/proc/{pid}/comm") as f:
            return f.read().strip()
    except OSError:
        return "?"


def tree(root):
    """root and all its descendants."""
    kids = {}
    for d in os.listdir("/proc"):
        if d.isdigit():
            st = _stat(d)
            if st:
                kids.setdefault(st[0], []).append(int(d))
    out, todo = set(), [root]
    while todo:
        p = todo.pop()
        if p not in out:
            out.add(p)
            todo.extend(kids.get(p, []))
    return out


def holders(path, allowed_pids=(), allowed_sids=()):
    """processes that have `path` open and are neither allowed pids nor in an allowed session."""
    found = []
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        pid = int(d)
        try:
            fds = os.listdir(f"/proc/{d}/fd")
        except OSError:
            continue
        for fd in fds:
            try:
                if os.readlink(f"/proc/{d}/fd/{fd}") != path:
                    continue
            except OSError:
                continue
            st = _stat(pid)
            if pid not in allowed_pids and (not st or st[1] not in allowed_sids):
                found.append(f"pid {pid} ({_comm(pid)})")
            break
    return found


def tracers(pids):
    found = []
    for p in pids:
        try:
            with open(f"/proc/{p}/status") as f:
                for line in f:
                    if line.startswith("TracerPid:"):
                        t = int(line.split()[1])
                        if t:
                            found.append(f"pid {t} ({_comm(t)}) is tracing pid {p} ({_comm(p)})")
                        break
        except (OSError, ValueError):
            pass
    return found


def check_outer():
    """the terminal the master password is typed on: only this pane's own processes may hold it."""
    found = tracers([os.getpid(), os.getppid()])
    if os.isatty(0):
        found += holders(os.ttyname(0), allowed_sids={os.getsid(0)})
    return found


def check_inner(child, slave):
    """the CLI's private terminal: only what the CLI's own launch started may hold it — its process tree
    and its session (the child called setsid; no outside process can join a session). Flatpak's D-Bus
    proxy (bwrap + xdg-dbus-proxy) is started that way and shares the terminal. Nobody may trace us or it."""
    pids = tree(child)
    return holders(slave, allowed_pids=pids, allowed_sids={child}) + tracers(pids | {os.getpid()})


# ── the key: from SX_KEY_CMD's stdout straight into memory (a pipe only we hold) ─────────────────────────
def wipe(buf):
    for i in range(len(buf)):
        buf[i] = 0


def fetch_key():
    cmd = os.environ.get("SX_KEY_CMD")
    if not cmd:
        fail("no key command (SX_KEY_CMD) — run me through nexus-simplex-cli.sh")
    r, w = os.pipe()
    p = subprocess.Popen(["sh", "-c", cmd], stdout=w, close_fds=True)   # stdin/stderr: the terminal
    os.close(w)
    key = bytearray()
    while True:
        chunk = os.read(r, 4096)
        if not chunk:
            break
        key += chunk
    os.close(r)
    rc = p.wait()
    while key[-1:] in (b"\n", b"\r"):
        key.pop()
    if rc != 0 or len(key) < MIN_KEY:
        wipe(key)
        return None
    return key


# ── the CLI on its own private terminal ───────────────────────────────────────────────────────────────────
def spawn(cmd):
    m, s = os.openpty()
    slave = os.ttyname(s)
    size = struct.pack("HHHH", 45, 160, 0, 0)                  # a 0×0 screen breaks the CLI's line editor
    if os.isatty(0):
        cur = fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8)
        if all(struct.unpack("HHHH", cur)[:2]):
            size = cur
    fcntl.ioctl(m, termios.TIOCSWINSZ, size)
    pid = os.fork()
    if pid == 0:
        try:
            os.close(m)
            os.setsid()
            fcntl.ioctl(s, termios.TIOCSCTTY, 0)
            for fd in (0, 1, 2):
                os.dup2(s, fd)
            if s > 2:
                os.close(s)
            for k in ("SX_KEY_CMD", "SX_CORE_CMD", "SX_SESSION"):
                os.environ.pop(k, None)
            os.execvp("sh", ["sh", "-c", cmd])
        finally:
            os._exit(127)
    os.close(s)
    return pid, m, slave


def stop_child(pid, m, quit_cmd=b"/q\r", wait=15):
    try:
        if quit_cmd:
            os.write(m, quit_cmd)
    except OSError:
        pass
    end = time.monotonic() + wait
    while time.monotonic() < end:
        try:
            if select.select([m], [], [], 0.5)[0]:
                os.read(m, 65536)                      # drain, never shown
        except OSError:
            pass
        done, _ = os.waitpid(pid, os.WNOHANG)
        if done:
            return
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(pid, sig)
        except ProcessLookupError:
            return
        time.sleep(1)


def expect(m, pattern, seconds, show=False):
    """read the CLI's output until `pattern` (matched on text without colour codes). Output is relayed to
    our stdout only when show=True. Returns True on match, False on timeout or CLI exit."""
    seen = b""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if not select.select([m], [], [], 0.5)[0]:
            continue
        try:
            data = os.read(m, 65536)
        except OSError:
            return False
        if not data:
            return False
        if show:
            os.write(1, data)
        seen = (seen + ANSI.sub(b"", data))[-8192:]
        if pattern.search(seen):
            return True
    return False


def settle(m, quiet=QUIET, longest=15.0):
    """wait until the CLI has been silent for `quiet` seconds — it switches its terminal into line-editor
    mode right after a prompt and throws away anything typed before that. Output read here is dropped."""
    end = time.monotonic() + longest
    while time.monotonic() < end:
        if not select.select([m], [], [], quiet)[0]:
            return True
        try:
            if not os.read(m, 65536):
                return False
        except OSError:
            return False
    return True


def detach_client():
    s = os.environ.get("SX_SESSION")
    if s and os.environ.get("TMUX"):
        subprocess.run(["tmux", "detach-client", "-s", s], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


# ── modes ─────────────────────────────────────────────────────────────────────────────────────────────────
def mode_run():
    core = os.environ.get("SX_CORE_CMD") or fail("no core command (SX_CORE_CMD)")
    say("·", "SimpleX core — unlock")
    found = check_outer()
    if found:
        say("✗", "not unlocking — something else is watching this terminal: " + "; ".join(found))
        time.sleep(3)
        detach_client()
        raise SystemExit(1)
    key = fetch_key()
    if key is None:
        say("✗", "could not read the key (wrong master password, or the entry/vault is missing)")
        time.sleep(3)
        detach_client()
        raise SystemExit(1)

    pid, m, slave = spawn(core)
    fed, up, saved = False, False, None
    seen = b""

    def winch(*_):
        try:
            fcntl.ioctl(m, termios.TIOCSWINSZ, fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            pass
    if os.isatty(0):
        signal.signal(signal.SIGWINCH, winch)
    status = 1
    kbd_open = True
    prompt_seen = False
    try:
        while True:
            fds = [m] + ([0] if fed and kbd_open else [])   # keyboard ignored until the key is in
            r = select.select(fds, [], [], QUIET if prompt_seen and not fed else 1.0)[0]
            if not r and prompt_seen and not fed:
                # the CLI went quiet at its key prompt: its terminal is set up, nothing typed gets dropped
                found = check_inner(pid, slave)
                if found:
                    wipe(key)
                    say("✗", "not sending the key — something else is watching the core: " + "; ".join(found))
                    stop_child(pid, m, quit_cmd=None, wait=1)
                    time.sleep(3)
                    break
                os.write(m, bytes(key) + b"\r")
                wipe(key)
                fed, seen = True, b""
                if os.isatty(0):
                    saved = termios.tcgetattr(0)
                    tty.setraw(0)
                continue
            if m in r:
                try:
                    data = os.read(m, 65536)
                except OSError:
                    data = b""
                if not data:
                    break
                os.write(1, data)
                if not up:
                    seen = (seen + ANSI.sub(b"", data))[-8192:]
                    if not fed and not prompt_seen and KEY_PROMPT.search(seen):
                        prompt_seen = True                 # the key goes in once the CLI is quiet
                    elif CORE_UP.search(seen):
                        up = True
                        if not fed:
                            wipe(key)
                            say("!", "the database is NOT encrypted — it opened without a key")
                            fed = True
                            if os.isatty(0):
                                saved = termios.tcgetattr(0)
                                tty.setraw(0)
                        detach_client()                # the unlock window gets its terminal back
            if 0 in r:
                data = os.read(0, 4096)
                if data:
                    os.write(m, data)
                else:
                    kbd_open = False
        try:
            _, st = os.waitpid(pid, 0)
            status = os.waitstatus_to_exitcode(st) if up else 1
        except ChildProcessError:
            status = 0 if up else 1
    finally:
        if key:
            wipe(key)
        if saved is not None:
            termios.tcsetattr(0, termios.TCSADRAIN, saved)
        if not up:
            detach_client()
    raise SystemExit(status)


def mode_create(name):
    core = os.environ.get("SX_CORE_CMD") or fail("no core command (SX_CORE_CMD)")
    pid, m, _ = spawn(core)
    if not expect(m, re.compile(rb"display name:"), 40):
        stop_child(pid, m, quit_cmd=None, wait=1)
        fail("the CLI did not ask for a display name")
    settle(m)
    os.write(m, name.encode() + b"\r")
    if not expect(m, re.compile(rb"to show this message"), 30):
        stop_child(pid, m, wait=5)
        fail("the profile was not created")
    stop_child(pid, m)
    say("✓", f"profile \"{name}\" created")


def mode_encrypt():
    core = os.environ.get("SX_CORE_CMD") or fail("no core command (SX_CORE_CMD)")
    found = check_outer()
    if found:
        fail("not encrypting — something else is watching this terminal: " + "; ".join(found))
    key = fetch_key()
    if key is None:
        fail(f"could not read the key (wrong master password, missing entry, or shorter than {MIN_KEY} characters)")
    pid, m, slave = spawn(core)
    try:
        if not expect(m, CORE_UP, 40):
            stop_child(pid, m, quit_cmd=None, wait=1)
            fail("maintenance mode did not start")
        settle(m)                                  # its prompt is up and its terminal is ready
        found = check_inner(pid, slave)
        if found:
            stop_child(pid, m, quit_cmd=None, wait=1)
            fail("not sending the key — something else is watching the CLI: " + "; ".join(found))
        # The CLI's line editor redraws the line on every keystroke, so its output now holds every prefix
        # of the key: it is read here and dropped — never shown, never logged.
        os.write(m, b"/db encrypt " + bytes(key) + b"\r")
        wipe(key)
        # the answer arrives as ">  ok" (prompt, then ok) in the raw stream
        confirmed = expect(m, re.compile(rb"(?:^|[\r\n])[> \t]*ok[ \t]*[\r\n]"), 60)
        stop_child(pid, m)
    finally:
        wipe(key)
    if not confirmed:
        fail("encryption did not confirm")
    say("✓", "database encrypted")


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "run":
        mode_run()
    elif mode == "create" and len(sys.argv) == 3 and sys.argv[2]:
        mode_create(sys.argv[2])
    elif mode == "encrypt":
        mode_encrypt()
    else:
        fail("usage: nexus-simplex-keyfeed.py run | create NAME | encrypt   (run through nexus-simplex-cli.sh)", 2)


if __name__ == "__main__":
    main()
