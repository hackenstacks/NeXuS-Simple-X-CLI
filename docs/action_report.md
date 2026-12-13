# NeXuS-Simple-X-CLI - Action Report

**Project:** /home/user/NeXuS/projects/NeXuS-Simple-X-CLI
**Created:** 2026-12-12

---


## NeXuS Simple-X-CLI created: SimpleX core wrapper (Flatpak runtime, KeePassXC key, Tor, desktop pairing) (2026-12-12 22:40)

**Status:** ✅ TESTED (throwaway vault + profile) · 🔵 official core not created yet (user runs init)
**What:** New project NeXuS-Simple-X-CLI: nexus-simplex-cli.sh runs the SimpleX CLI as a headless core inside the SimpleX Flatpak runtime; desktop links to it (one core, two windows).
**Why:** User: 'create an official Simple-X-CLI', 'create a fossil also', 'very detailed readme'. Alpine can't run the glibc CLI natively; two separate instances would confuse — so one core, desktop as window.
**How:** POSIX sh. Key from KeePassXC (nexus.kdbx + key file) via keepassxc-cli, pasted into the CLI's key prompt through a tmux buffer filled by printf (never in argv, never on screen, buffer deleted). init = create profile → maintenance mode -m → /db encrypt (pasted) → pane history cleared. start refuses when Tor SOCKS is closed. pair decodes the desktop's QR from the newest screenshot (OpenCV), /connect remote ctrl, prints the session code; verify only after the user compares. update: official release, SHA-256 vs GitHub digest AND release notes (SHA2-256(<file>)= <hash>), old binary archived as <version>-<hash12>, never overwritten.
**Testing:** throwaway vault/profile/tmux socket: T1 duplicate entry titles refused; T2 init → encrypted DB + conf; T3 status; T4 start over Tor; T5 send /users; key leak scan 0 on screen / 0 in /proc/*/cmdline / 0 tmux buffers; links; stop; update 'already on'; full update cycle v7.1.6↔v7.1.7 in scratch (both hashes verified, archive by hash); pair against an expired QR → clear refusal; desktop 'already running'; unknown cmd refused. Bugs found + fixed: ':=' made empty SIMPLEX_SOCKS/KEYFILE fall back to defaults → '='; misleading not-found message; archive name collision (7.1.6 and 7.1.7 both report v7.1.6.0); release-notes hash format. NOT tested: pair/verify against a live desktop through the wrapper (done manually earlier the same day with the same commands); the real vault (needs the user's master password).
**Files:** nexus-simplex-cli.sh, nexus-simplex-cli.help.md, README.md, .fossil-settings/ignore-glob, docs/action_report.md — Fossil ~/museum/nexus-simplex-cli.fossil.
**Dependencies:** flatpak chat.simplex.simplex, tmux, keepassxc-cli, Tor :9050, python3+OpenCV (pair), curl+jq (update), nc.

---


## Bifrost SimpleX tile — click launches core unlock window + desktop (2026-12-12 23:05)

**Status:** ✅ TESTED (launcher + Bifrost logic) · 🔵 live after user restarts Bifrost
**What:** A SimpleX tile in Bifrost. Click → if the core is stopped, a terminal window 'SimpleX core — unlock' opens for the KeePassXC master password (no core yet → first-time-setup window asks for the name and runs init); then the SimpleX desktop opens. Help page at /simplex/.
**Why:** User: 'build the bifrost tile also when that tile is selected have it launch simplex with the correct wrappers and cmds'. Bifrost must never hold or serve the key (agreed earlier: bad idea).
**How:**
- Bifrost (_app_launch): apps with a start command but no backend port were always 'up' and never launched. Now launch-only: every click runs the start command, 20 s cooldown kept. Backend apps and static-only apps unchanged.
- Wrapper: new 'launch' command + session_env/borrow_env/open_terminal helpers. Bifrost is an OpenRC service with no WAYLAND_DISPLAY/DISPLAY/XDG_RUNTIME_DIR/bus, so launch finds them from session processes (mako, foot…) or the wayland socket, then opens footclient -E (fallback foot, qterminal). Idempotent; never prompts in place; never pairs/verifies. 'desktop' now uses the same session finder.
- nexus.env: NEXUS_APP_SIMPLEX_prefix/static/start/label/icon (no secrets), appended after an org copy.
- web/index.html: what happened, pairing steps, commands, notes; doc links start the Fossil Forge first.
**Files:** nexus-simplex-cli.sh, web/index.html (new), README.md, nexus-simplex-cli.help.md; bifrost-bridge/server/nexus_web_server.py; ~/NeXuS/secrets/nexus.env (5 lines); docs/notes/nexus-services_changelog.md row 19.
**Backups:** Fossil nexus-simplex-cli bfcd2fd9 → 8972bbc3 (+ org-2026-12-12-nexus-simplex-cli.sh); bifrost-bridge 9e8c6c1d → 7ecff446 (+ server/org-2026-12-12-nexus_web_server.py); secrets/org-2026-12-12-nexus.env (600, not in Fossil); notes 55577bc3.
**Testing:**
- Stripped env like Bifrost's (env -i, no display vars), throwaway core + key: unlock window opened, core up over Tor in 6 s; 2nd launch → 'core already running', no window; desktop 'already running'. Key: 0 in /proc/*/cmdline, 0 on screen, 0 tmux buffers.
- First-time branch with a fake headless terminal: prompt shown, empty name → no init, 0 files.
- Bifrost logic unit test (module loaded in isolation): launch-only → launched, 2nd click → booting (cooldown), static-only → up, live backend → up.
- Registry built from the real nexus.env: SIMPLEX registered, /launch/SIMPLEX, help page found. py_compile ok, sh -n ok, shellcheck clean, page JS node --check ok.
- NOT tested yet: the real click after the Bifrost restart; desktop opening from Bifrost when it is closed (desktop was running during tests); the 'unlock window already waiting' guard.
**Dependencies:** footclient/foot (or qterminal), a logged-in graphical session, Tor running.

---


## Sealed key pipe — KeePassXC → SimpleX with nothing in between (2026-12-13 00:05)

**Status:** ✅ TESTED (throwaway core + throwaway vault) · 🔵 secret-service source untested (needs session-bus fix + KeePassXC settings)
**What:** The database key now goes from keepassxc-cli through a pipe only the feeder holds, straight into the CLI's own private pty. No tmux buffer, no send-keys, nothing on screen/argv/env/disk. Quiet snoop check before the key moves; private tmux config.
**Why:** User: 'my concern is grabbing the key before flushed from buffer'; 'can we use an encrypted space that only simplx and keepass have access'. The old path held the key in a tmux buffer for a few ms (poller: 0 hits in 2 unlocks — rare, not never). Also: the old hair-trigger tmux watcher (nexus-tmux-watch, wired to nexus-lockdown) greps ps for any 'tmux … send-keys' → the wrapper would have triggered a full lockdown if it were ever revived.
**How:**
- nexus-simplex-keyfeed.py (new): modes run / create / encrypt. run = the core pane's program: snoop check of its own terminal → keepassxc-cli into a private pipe → CLI on its own pty → waits until the CLI is quiet at its key prompt → snoop check of the CLI's terminal (holders outside the core's own launch/session, tracers) → types key → relays the terminal → detaches the tmux client when up or failed. encrypt never shows CLI output (the line editor redraws every keystroke, so it holds every prefix of the key).
- nexus-simplex-cli.sh: key_cmd builds the command only (keepassxc | file | secret-service); init/start rewritten around the feeder; start attaches the core's own window for the master password; paste_to without send-keys; alive() (dead-pane aware); tmux -f nexus-simplex-tmux.conf.
- nexus-simplex-tmux.conf (new): prefix C-a, clipboard off, remain-on-exit failed; no plugins/hooks/run-shell.
**Files:** nexus-simplex-keyfeed.py, nexus-simplex-tmux.conf (new); nexus-simplex-cli.sh, README.md (§1 §2 §4 §5 rows 17–19 §6 §8 §10 §11 §12), nexus-simplex-cli.help.md.
**Backups:** Fossil 22deafd4/c60336d6 → e93358dd; org-2026-12-12-nexus-simplex-cli.sh.
**Testing:** file key detached start ✓; 0 key in any cmdline/environ/screen; private tmux: prefix C-a, clipboard off, 0 hooks, pane program python3; send/stop without send-keys ✓; keepassxc without a terminal → refused ✓; keepassxc typed in the core's window (pty harness) → up + self-detach ✓; staged snooper on the pane tty → refused, key never read ✓; secret-service without bus → clean refusal ✓; init on a fresh DB → encrypted (random header), 0 eight-char key pieces in output ✓; start of that DB → encrypted per status, 0 pieces in scrollback ✓; Bifrost window path with session bus (headless) ✓.
**Bugs found and fixed during testing:** encrypt 'ok' arrives as '>  ok' in the raw stream; the CLI drops input typed before it settles (feeder waits for 0.8 s of quiet); a 0×0 terminal breaks its line editor (default 45×160); Flatpak's bwrap + xdg-dbus-proxy legitimately share the CLI's terminal (allowed by the core's session); a sed slip blanked one feeder line (caught, repaired before commit).
**NOT tested yet:** the real vault + a real click from Bifrost; secret-service; inner-terminal snooper staged (same function as the tested outer check).
**Dependencies:** python3, tmux ≥ 3.3, keepassxc-cli; secret-tool for secret-service.

---


## GitHub repo + AGPL-3.0 license + session-notes gist (2026-12-13 00:17)

**Status:** ✅ TESTED (pushed, verified dev...origin/dev in sync)
**What:** Project mirrored to GitHub (private, branch dev, SSH remote), licensed AGPL-3.0-only with credits, build session notes published as a secret gist and linked from the README.
**Why:** User: 'create a github for this project', 'push all of it', credits 'designed by hackenstacks and coded by claude with hackenstacks@protonmail.com', 'liscense is agpl3 fully forkable must include original liscense with original creator and supply any changes to source code', 'push simple-x-session.txt as a gist … and link in'.
**How:** .gitignore first (mirrors Fossil ignore-glob + .fslckout, *.fossil, *.kdbx, *.keyx, *.env, secrets/) → git init → dev → first commit on dev; gh repo create --private --source . --push (SSH). LICENSE = official AGPL-3.0 text (GitHub licenses API); NOTICE = copyright, original repo, the three fork duties (keep license + creator, mark changes, share source — AGPL §4 §5 §13); SPDX + copyright + credit lines in the .sh/.py/.conf headers; README credit line + §14 Team + §15 License; tile page footer; help footer. Gist made from the user's /export after a full read: scratch paths → <scratchpad>, private names in a quoted scan pattern removed, KeePassXC settings readout redacted (vault posture).
**Files:** LICENSE, NOTICE, .gitignore (new); README.md, nexus-simplex-cli.help.md, nexus-simplex-cli.sh, nexus-simplex-keyfeed.py, nexus-simplex-tmux.conf, web/index.html.
**Backups:** Fossil b8053f89 → 9a857575 → 60e59de9 → ef2c29f5 → 916d7fc9; org-2026-12-13-* copies of every edited file.
**Testing:** sh -n, python ast parse, tmux conf loads; pre-push scans (private names, gmail, scratch paths, key material, test vault password) clean; git: f6ac0ea, 0455555, 2bff082 pushed; gist: 0 eight-char pieces of the test key, 0 private names.
**Open:** repo + gist are private/secret — user decides on public. No automatic Fossil→GitHub mirror script was found (nexus-fossil.sh has none; no fossil hooks) — this mirror was set up by hand.
**Dependencies:** gh (logged in, SSH protocol).

---


## Went public — repo + build-notes gist (2026-12-13 00:20)

**Status:** ✅ TESTED
**What:** Repo made public (user: 'ours should be public'); build notes republished as a public gist (GitHub can't flip a secret gist) and the README relinked.
**How:** Pre-flip scan of every pushed file, the full history, both gists as served by GitHub, and the descriptions: 0 token formats (GitHub, sk-, sk_/pk_, AWS, Google, Slack, JWT, Bearer, private keys, key=value secrets, nsec, SimpleX links), 0 of 41 real secret values (nexus.env + gh token, compared in memory, nothing printed), 0 private names, 0 @gmail. Two long strings flagged = screenshot file paths. GitHub detects the license as AGPL-3.0.
**Files:** README.md (gist link).
**Open:** the earlier secret gist still exists (same trimmed content) — delete only if the user says so.

---

