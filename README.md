# NeXuS Simple-X-CLI

*The SimpleX chat core for NeXuS — headless, encrypted, Tor-only, running inside the SimpleX Flatpak runtime.
The SimpleX desktop is its window. Built 2026-12-12.*

**Designed by** HackenStacks · **Coded by** Claude with HackenStacks · **Contact:** hackenstacks@protonmail.com · **License:** [AGPL-3.0](LICENSE) · [Build session notes](https://gist.github.com/hackenstacks/8188c1c52547163f4fa60e592dc67f82)

> **Status:** ✅ wrapper built + tested (throwaway profile, throwaway vault) · ✅ Bifrost tile live (Bifrost
> restarted 2026-12-12 23:14) · ✅ **sealed key pipe**: KeePassXC → SimpleX with nothing in between (tested
> 2026-12-13) · 🔵 the official core is created by you (`init`, or the tile's first-time window) · 🔴 separate
> user for SimpleX, Nemesis integration, own relays — planned (see [Next steps](#12-next-steps))

---

## Contents
1. [Quick start](#1-quick-start)
2. [What this is — in one minute](#2-what-this-is--in-one-minute)
3. [How SimpleX fits into NeXuS and Nemesis](#3-how-simplex-fits-into-nexus-and-nemesis)
4. [Architecture](#4-architecture)
5. [What we did and why (2026-12-12)](#5-what-we-did-and-why-2026-12-12)
6. [Commands](#6-commands)
7. [Daily use](#7-daily-use)
8. [Security model](#8-security-model)
9. [Troubleshooting](#9-troubleshooting)
10. [Settings](#10-settings)
11. [Files and locations](#11-files-and-locations)
12. [Next steps](#12-next-steps)
13. [Sources](#13-sources)
14. [Team](#14-team)
15. [License](#15-license)

---

## 1. Quick start

**Once:**
1. **KeePassXC** (unlocked) → new entry, title **`nexus-simplex-cli core key`**, password: click the dice → 40+
   characters → save (`Ctrl+S`). Any group. Only one entry with that title.
2. **Tor** on: `doas rc-service tor start`
3. **Create the core** (asks your KeePassXC master password twice):
   ```
   ~/NeXuS/projects/NeXuS-Simple-X-CLI/nexus-simplex-cli.sh init "<the name contacts will see>"
   ```

**Every session — one click:** Bifrost → **SimpleX** tile. If the core is stopped, a window titled
*"SimpleX core — unlock"* opens: type your KeePassXC master password there. The desktop opens too.
(No core yet? The window asks for the name contacts will see and does the `init` for you.)

**Or from a terminal:**
```
~/NeXuS/projects/NeXuS-Simple-X-CLI/nexus-simplex-cli.sh start      # the core's own window opens: master password once
~/NeXuS/projects/NeXuS-Simple-X-CLI/nexus-simplex-cli.sh status
```

**Link the desktop to the core** (first time, and whenever the link was removed):
1. Desktop → **Settings → Link a mobile** → **Print Screen right away** (the link lives ~1 minute).
2. `nexus-simplex-cli.sh pair` → prints a **session code**.
3. Same code on the desktop? → `nexus-simplex-cli.sh verify`. Different → `nexus-simplex-cli.sh send '/stop remote ctrl'`.

> Tip: `alias sx=~/NeXuS/projects/NeXuS-Simple-X-CLI/nexus-simplex-cli.sh` → `sx start`, `sx pair`, `sx status`.

---

## 2. What this is — in one minute

- **SimpleX** is a private messenger with **no user identifiers at all** — no phone number, no username, no
  public key that follows you. You connect through one-time invitation links; messages travel through relay
  servers (SMP) that can't see who talks to whom.
- SimpleX ships a desktop app and a **terminal client (CLI)**. The CLI is the scriptable one — it is what NeXuS
  automation (Nemesis) can drive.
- The official CLI is built for glibc. **Alpine is musl**, so it never ran here. The SimpleX **desktop Flatpak
  carries glibc**, so the CLI runs unchanged *inside the Flatpak's sandbox*. No container, no build from source.
- `nexus-simplex-cli.sh` wraps all of that: it keeps the CLI running as a **core** in a private tmux session,
  takes the database key from **KeePassXC** through a **sealed pipe** (straight into SimpleX — never through
  tmux, the screen, a command line or the disk), sends everything through **Tor**, links the desktop to the
  core, and updates the CLI with a double checksum check.
- **One core, two windows:** the core owns the database (contacts, groups, notes, files). The desktop is a
  *window* onto it via SimpleX's own "Link a mobile" feature. Nothing to sync, nothing duplicated.

---

## 3. How SimpleX fits into NeXuS and Nemesis

### The lane rule — one job per service, chosen by audience
From `~/NeXuS/docs/notes/nexus-comms-lanes_notes.md` (🔵 proposal, decisions pending):

| Who you talk to | Lane |
|---|---|
| **Everyone** (public) | Nostr (signed, npub = identity root) + IPFS (permanent) + MkDocs / Gists / txt / twtxt + snac (Fediverse) |
| **Trusted circle** (friends' NeXuS nodes) | RetroShare — chat, forums, channels, file library, RetroAI |
| **Individuals outside the circle** (phones, new contacts) | **SimpleX** — private 1:1 + small groups, private files (XFTP) |
| **Off-grid** (no network at all) | Briar *or* Bitchat (pick one) |
| **Other networks' communities** | Matrix (bridges) + IRC |

### SimpleX inside Nemesis (the sovereign identity & publication stack)
Nemesis is built on identity: *the namespace is a key*, the Nostr **npub** is the root. SimpleX is built on the
opposite — **no identity**. They don't compete; they complete each other:

| Nemesis needs | Who does it |
|---|---|
| "This is me", signed publications | Nostr npub + Keybase proof |
| Permanent public content | IPFS |
| Discovery | MkDocs + Gists |
| **"Reach me privately"** | **SimpleX** — the npub *signs* a SimpleX contact address and publishes it (Nostr event + Keybase folder). Anyone who trusts the npub can open a private, ID-free channel to you. Rotate = publish a new signed address. |
| **Private files to one person** | **SimpleX XFTP** (IPFS stays for public content) |

**Three integration points** (smallest first; details in `~/NeXuS/docs/notes/nemesis_stack_notes.md`):
1. **Identity binding** — Nemesis signs the core's SimpleX contact address with the npub. *(fits the lane rule)*
2. **Publish plugin** — Nemesis' plugin system (`lib/sovereign_plugins.sh`) could post each publication
   somewhere private. *Open decision:* under the lane rule, the circle's broadcast belongs to **RetroShare
   channels** and the public one to **Nostr**, so a SimpleX broadcast group would duplicate both.
3. **Own relays** — SMP + XFTP servers as `.onion` services (as the original v1 stack had), later over
   **Yggdrasil** (task 8). Then SimpleX works **inside an offline mesh**: Yggdrasil finds the peers, our relay
   carries the messages, no internet needed.

**Why the core is a separate profile from your personal account:** a SimpleX profile lives on exactly **one**
device. Your personal account and contacts live on your **phone** — it stays there. The core on this laptop holds
the **Nemesis** profile (its signed contact address, automation). The desktop can be a window onto either.
The desktop has **no profile of its own** (it shows *Create profile* whenever it isn't linked — seen
2026-12-12): since June it has been a window onto the phone. So there are exactly two cores and one window.

### Where it came from
SimpleX was **part of the original stack**:
- v1 `scripts-v1/nexus-hydra-network.sh` — mesh fallbacks *BATMAN-adv + Briar + SimpleX + WiFi mesh*; SimpleX with
  its **own local relay** (`smp_server: local`), transport Tor (the "bluetooth" part was Briar/BATMAN —
  SimpleX itself has no Bluetooth or Wi-Fi Direct).
- Hydra Dark Stack compose — service `simplex-smp` (profiles `hub` + `broadcast`), **commented out**.
- Hydra `nexus-init.sh` — profile "GRAND SLAM" = Studio + Briar + SimpleX + Radio.

---

## 4. Architecture

```
 ┌──────────────── your phone ────────────────┐        ┌──────────── this laptop ─────────────────────────────┐
 │ SimpleX app = core #1                      │        │                                                      │
 │ personal account + your contacts           │        │  SimpleX desktop (Flatpak 7.1.7) = the WINDOW        │
 │ "Use from desktop" ──────────── same Wi-Fi ├───────►│    ├─ no profile of its own (window only)            │
 └────────────────────────────────────────────┘        │    ├─ linked: phone   (Link a mobile ← phone scans)   │
                                                       │    └─ linked: core #2 (Link a mobile ← sx pair)      │
                                                       │                     ▲ xrcp (local TLS, session code)  │
                                                       │  tmux -L nexus-simplex · own config, no plugins/hooks │
                                                       │   └─ flatpak run chat.simplex.simplex (sandbox, glibc)│
                                                       │       └─ simplex-chat 7.1.6.0  = core #2 (Nemesis)    │
                                                       │           db: ~/.var/app/…/data/nexus-core/nexus_*.db │
                                                       │           (SQLCipher-encrypted)                       │
                                                       │   key ◄── KeePassXC nexus.kdbx (password + key file)  │
                                                       │     → sealed pipe (nexus-simplex-keyfeed.py) → the    │
                                                       │     CLI's own pty: never tmux/screen/argv/env/disk    │
                                                       │                                                      │
                                                       │   all server traffic ──► Tor SOCKS 127.0.0.1:9050     │
                                                       └───────────────────────────────┬──────────────────────┘
                                                                                       ▼
                                                     SimpleX SMP / XFTP relays (today: preset servers;
                                                     later: our own .onion relays, then over Yggdrasil)
```

---

## 5. What we did and why (2026-12-12)

Everything below was done in one session; each step is in the reports (`~/NeXuS/claude/docs/action_report.md`)
and Taskwarrior tasks 10 + 11.

| # | Step | What we found / did |
|---|---|---|
| 1 | **"One core protocol we neglected is SimpleX"** | Found it in v1, the Hydra compose (commented out) and nexus-init "GRAND SLAM". Taskwarrior **task 10**. |
| 2 | **Nemesis design look** | SimpleX = the private, ID-free lane next to Nostr/IPFS. Three integration points. Notes: `nemesis_stack_notes.md`. |
| 3 | **Is SimpleX installed?** | Desktop **Flatpak 7.0.0** installed, with data from 2026-06-30 (its link to the phone — the desktop turned out to have no profile of its own, see step 17). The CLI in `~/.local/bin` (v6.5.5) was a glibc build that **had never run** on Alpine (`__*_chk`, `fcntl64` missing; `gcompat` not enough). |
| 4 | **Build from source?** | Toolchain present (Alpine GHC 9.10.3, cabal 3.16), but SimpleX pins **GHC 9.6.3**; no Alpine package; releases are glibc only; Nix static build = a day+ and doas. Verdict: building only buys verifiability; not needed to run. |
| 5 | **CLI inside the Flatpak runtime** | `flatpak run --command=sh --filesystem=~/.local/bin:ro chat.simplex.simplex -c simplex-chat …` → **runs**. Chosen approach (user: "i like the idea of running the cli inside the flatpak"). |
| 6 | **CLI updated** | v6.5.5 → release **v7.1.7** (`simplex-chat-ubuntu-24_04-x86_64`), SHA-256 `83267cd1…` matched GitHub's digest **and** the release notes. The binary reports **v7.1.6.0** (upstream didn't bump the CLI string). Old binary archived. |
| 7 | **Notification error** (`ToasterException`) | Not SimpleX's fault: the **labwc sessions start without a D-Bus session bus** (`Exec=labwc`; sway already uses `dbus-run-session`). Fix prepared: `Exec=dbus-run-session labwc` in the 3 NeXuS session files (Fossil `nexus-system-config`). Changelog row 18. |
| 8 | **Desktop updated** | 7.0.0 → **7.1.7**; the old running instance stopped cleanly (it still ran the old build). |
| 9 | **"Two instances = confusion" / "maybe a sync feature"** | A sync of two profiles is impossible by SimpleX design (each contact = encryption state on one device; export/import *moves*, never syncs). Instead: **one core, two windows** via "Link a mobile". |
| 10 | **The test** | Throwaway core `nexus-test-core` (Tor off → no server traffic). Desktop showed only a QR code (no share link) → decoded the QR from a screenshot with OpenCV → `/connect remote ctrl` → first try expired, second connected → **session code compared by the user** → `/verify` → *"remote controller 1 session started with Desktop"*. Group made in the CLI appeared in the desktop; group made in the desktop appeared in the CLI; the core still took its own commands while linked. ✅ |
| 11 | **Offline mesh?** | SimpleX has **no Bluetooth / Wi-Fi Direct / peer discovery**. Peers in an offline mesh: Briar or Bitchat (phones), Yggdrasil multicast (laptops), Reticulum (radio). SimpleX rides on top with its own relay. |
| 12 | **RetroShare + no overlap** | Comms lanes proposal by audience — `nexus-comms-lanes_notes.md`, **task 11** (5 decisions). |
| 13 | **Where does the key live?** | Traced the 2026-10-11 setup: KeePassXC `nexus.kdbx` (password + key file) = browser autofill, SSH agent, hand-kept secrets, Nemesis keys; `pass` initialised but **empty**; API keys in `nexus.env` via Bifrost; `nexus-vault` designed to replace them all later. → The core's key goes into **KeePassXC**; the wrapper only **reads** it. |
| 14 | **Key handling tests** | Encrypted DB without `-k` → the CLI *asks* for the key → the wrapper pastes it through a tmux buffer (fed by the shell builtin `printf`): **not on screen, not in any process's command line, buffer deleted**. New database: create → maintenance mode `-m` → `/db encrypt` (pasted) → verified on restart. |
| 15 | **The wrapper** | `nexus-simplex-cli.sh` — init/start/stop/status/attach/tail/send/pair/verify/links/unlink/desktop/update/version. Tested end to end with a throwaway vault and profile (results in `docs/action_report.md`). |
| 16 | **Bifrost tile** ("when that tile is selected have it launch simplex with the correct wrappers and cmds") | Bifrost is a background service: **no display, no keyboard**, and SimpleX has **no web port** to check. So: (a) Bifrost learned *launch-only* apps — a start command but no port → every click runs it (20 s double-click guard); (b) new `launch` command finds the graphical session on its own and opens a **terminal window** for the master password; (c) a help page at `/simplex/`. Bifrost never holds or serves the key (user asked; answer: bad idea — whoever reaches Bifrost would get the key). Tested from a stripped environment like Bifrost's. |
| 17 | **Desktop settings check** (screenshots) | Private routing *Always*, downgrade only *when IP hidden* ✅. **"Use SOCKS proxy" was off** → the desktop's own connections went direct → turn it on (`127.0.0.1:9050`). The desktop shows *Create profile* behind settings = **no profile of its own** (corrects §12 item 6). |
| 18 | **Sealed key pipe** ("my concern is grabbing the key before flushed from buffer"; "an encrypted space that only simplex and keepass have access") | The old path put the key in a tmux buffer for a few ms (a poller caught 0 of 2 unlocks — rare, not never). Rebuilt: `nexus-simplex-keyfeed.py` is the core pane's program; it runs keepassxc-cli into a **pipe only it holds** and types the key straight into the CLI's **own private pty**. No tmux buffer, no `send-keys` (which also means the old hair-trigger tmux watcher could never mistake it for an attack), nothing on screen. Before the key moves: a quiet **snoop check** (other holders of either terminal, tracers) → refuse + stop, nothing else locked. The private tmux server loads **only** `nexus-simplex-tmux.conf` (no plugins/hooks/clipboard). Tested: staged snooper caught and the key never read; 0 eight-character pieces of the key in any output or scrollback; init/start/launch/Bifrost path all pass. Lessons: SimpleX's line editor redraws every keystroke (raw output holds every prefix of a typed command → encrypt output is never shown); it drops input typed before it settles (feeder waits for quiet); a 0×0 terminal breaks it; Flatpak's D-Bus proxy legitimately shares the CLI's terminal (allowed by session). |
| 19 | **Options weighed** | CopyQ/clipboard ✗ (any app in the session can read it) · KeePassXC Auto-Type by window title ✗ (titles are spoofable, types via X11) · private TOTP ✗ for this (a gate a same-user program can skip; adds no encryption) · KeePassXC **Secret Service** with one exposed group + confirm on access ✓ (built in; ready as `SIMPLEX_KEY_SOURCE=secret-service`) · **hardware key** challenge-response for the vault ✓ (built in) · **separate user for SimpleX** ✓✓ (parked, B) — "if you can, any can": a program running as you can read panes, transcripts, screenshots; only a separate user closes that. |
---

## 6. Commands

```
nexus-simplex-cli.sh <command>
```

| Command | What it does | Notes |
|---|---|---|
| `init "<name>"` | Creates the core profile `<name>`, then encrypts its database with the key from KeePassXC — through the sealed pipe | First time only; refuses if a database exists. Two master-password prompts (find the entry, then the key). Checks the file really is encrypted afterwards. Writes `~/.config/nexus/simplex-cli.conf` (entry path, no secrets). |
| `start` | Starts the core over Tor; the core's **own window** opens for the master password and closes itself when the core is up | Refuses if Tor is closed (`SIMPLEX_ALLOW_NO_TOR=1` overrides for local-only work). Needs a terminal for `keepassxc`; none for `file`/`secret-service`. Refuses (and stops) if the snoop check finds anyone watching. |
| `stop` | `/q`, waits ≤ 15 s, closes the session | |
| `status` | Versions, database (encrypted?), key source, Tor, core, last link | Warns loudly if the database is **not** encrypted. |
| `attach` | The core's own chat screen | Detach: tmux prefix (Ctrl-a) then `d`. `/help` inside lists every SimpleX command. |
| `tail [N]` | Last N lines of the core's screen | |
| `send "/cmd"` | One SimpleX command, prints the answer | e.g. `send '/users'`, `send '/address'` |
| `pair [png]` | Decodes the desktop's QR from the newest screenshot (or the PNG given), connects, prints the session code | Needs python3 + OpenCV. Clear message when the link expired. |
| `verify` | Confirms the pending session code | **Only after you compared the code with the desktop.** |
| `links` · `unlink <id>` | List / remove linked desktops | |
| `launch` | **What the Bifrost tile runs:** core down → unlock window (terminal) for the master password; no core yet → first-time-setup window; then the desktop | Safe to run twice (core running → nothing opens). Finds the graphical session itself, so it works from Bifrost. Never prompts in place, never pairs or verifies. |
| `desktop` | Starts the SimpleX desktop inside the graphical session | Finds display + session bus from running session programs (mako, foot…), so notifications work even before the login fix. |
| `update [tag]` | Installs the official CLI release | Checks SHA-256 against GitHub's digest **and** the release notes (`SHA2-256(<file>)= <hash>`); archives the old binary as `simplex-chat-<version>-<hash12>`; never overwrites an archive. |
| `version` | CLI version | |

---

## 7. Daily use

**Start / stop** — Bifrost → **SimpleX** tile (unlock window + desktop), or:
```
sx start        # KeePassXC master password → "core running — Current user: <name>"
sx status
sx stop
```

**Talk from the terminal** — `sx attach`, then SimpleX's own commands, e.g.:
| SimpleX command | Does |
|---|---|
| `/help` | all commands |
| `/address` (`/ad`) | create your long-term contact address (this is what Nemesis would sign) |
| `/show_address` (`/sa`) | show it |
| `/connect <link>` (`/c`) | connect via someone's link |
| `/contacts` · `/groups` | lists |
| `@name hello` · `#group hello` | send |

**Or from the desktop** — once linked, open the desktop, pick the core's profile, and use it like any profile.
The core keeps working in the background either way.

**Your phone** stays your personal core. To use it from the desktop: desktop → *Settings → Link a mobile*,
phone → *Settings → Use from desktop* → scan (same Wi-Fi).

---

## 8. Security model

| Concern | How it's handled |
|---|---|
| **Database at rest** | SQLCipher-encrypted (`/db encrypt` at init). `status` warns if it isn't. Database folder mode 700. |
| **The key** | Lives in KeePassXC (`nexus.kdbx`, unlocked with password **+ key file**). The wrapper **reads** it per start; it never writes to the vault. |
| **Key exposure** | **Sealed pipe** (`nexus-simplex-keyfeed.py`): keepassxc-cli → a pipe only the feeder holds → typed into the CLI's own private pty. Never in tmux (no buffer, no send-keys), never on screen, in any command line, in the environment or on disk. The `/db encrypt` echo at init stays inside the feeder. Tested 2026-12-13: 0 hits of the key — or any 8-character piece of it — in output, scrollback, `/proc/*/cmdline`, `/proc/*/environ`; no tmux buffers. |
| **Snoop check** | Right before the key moves, quietly: nobody else holds the terminal the master password is typed on, nobody else holds the CLI's terminal (only what the core's own launch started — incl. Flatpak's D-Bus proxy), nobody traces the feeder or the CLI. Found → key not sent, core stopped, finding shown. **Nothing else is locked** (unlike the old hair-trigger watcher). |
| **Private tmux server** | `tmux -L nexus-simplex -f nexus-simplex-tmux.conf`: your tmux.conf, plugins, hooks and clipboard bridges never load next to the core. Clipboard off. |
| **Memory** | `kernel.yama.ptrace_scope = 1`: other programs can't read the feeder's, tmux's or the core's memory. KeePassXC is also non-dumpable and hides its window from screenshots. |
| **Honest limit** | A program already running **as you** can still read your other panes, Claude Code transcripts and screenshots, or edit this wrapper. Closing that needs SimpleX under its **own user** (§12, parked "B"). |
| **Network** | All server traffic through Tor (`--socks-proxy 127.0.0.1:9050`); `start` refuses when Tor is closed. Direct (clearnet) only if you set `SIMPLEX_SOCKS=""` on purpose — `status` then warns. |
| **Sandbox** | The CLI runs inside the Flatpak sandbox: sees only its binary folder (read-only) and its data folder. |
| **Desktop link** | SimpleX's xrcp protocol (TLS, local network). Every new link needs **your** session-code comparison; the wrapper never verifies on its own. |
| **Updates** | Official GitHub release only; SHA-256 must match GitHub's digest **and** the release notes (when both exist); refuses when no hash is published. |
| **Archive, never delete** | Old binaries kept in `~/NeXuS/archive/simplex-chat/`, named by version + hash. |
| **Version control** | Fossil `~/museum/nexus-simplex-cli.fossil`; ignore list blocks `*.db`, `*.key`, `*.png` (QR screenshots), binaries. |
| **No API port** | The core's WebSocket API (`-p`) is **not** opened. If it ever is: `127.0.0.1` only, through Bifrost. |
| **Bifrost tile** | Bifrost only *starts* `nexus-simplex-cli.sh launch` (same-origin POST, local only). It never holds, serves or sees the key — you type the master password into the terminal window on your own screen. The tile never pairs or verifies a desktop link. |
| **Firewall** | Linking the desktop to the core stays on this machine — **no firewall rule needed**. Only linking your **phone** over Wi-Fi uses a port: random per link unless you fix it (✏️ next to the address); then allow it from the home network on wlan0 only — never open it to everything. |

---

## 9. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Error relocating …: __memcpy_chk: symbol not found` | Running the glibc CLI directly on Alpine | Always go through the wrapper (it runs the CLI inside the Flatpak) |
| Desktop: `ToasterException … Failed to show toast` | The desktop has no D-Bus session bus | `sx desktop`, or install the login fix (§12) and log in again |
| `Cannot use file /tmp/hsperfdata_user/3 because it is locked` | Another desktop instance is still running | Quit it from the tray (or `kill <pid>`), then start again |
| `pair`: "the desktop link expired" | The QR's ~1-minute window passed | Open *Link a mobile* again, screenshot **immediately**, `sx pair` |
| `start`: "Tor SOCKS … is closed" | Tor not running | `doas rc-service tor start` |
| `start`: "the core did not open — wrong key?" | Wrong entry / key | Check the entry in KeePassXC; `cat ~/.config/nexus/simplex-cli.conf` shows which entry path is used |
| `init`: "N entries titled …" | Same title twice in the vault | Keep one, or put the full path in `~/.config/nexus/simplex-cli.conf` |
| `init`: "no entry … — or the vault did not open" | Missing entry, or wrong master password / key file | Create the entry in the GUI; retry |
| `update`: "SHA-256 mismatch" | Download corrupted or tampered | Nothing was installed. Retry later; if it repeats, stop and investigate |
| Desktop still old after `flatpak update` | The running instance keeps the old build | Quit and start the desktop again |
| Tile clicked, no window appeared | Core already running (nothing to unlock), or the launcher failed | `tail ~/NeXuS/logs/apps/simplex.log`; `sx status` |
| Log says "no graphical session found" | No Wayland/X display found for your user | Log in to the desktop session first; the tile can't open windows on a bare console |
| Unlock window: "Tor SOCKS … is closed" | Tor not running (it doesn't start at boot yet) | `doas rc-service tor start`, then click the tile again |
| Desktop's own traffic not via Tor | Desktop → *Network & servers → Use SOCKS proxy* is off | Turn it on: `127.0.0.1`, port `9050` |

---

## 10. Settings

All settings are environment variables; `init` also writes `~/.config/nexus/simplex-cli.conf` (entry path only).
Full table: `nexus-simplex-cli.help.md`. The ones you're most likely to touch:

| Variable | Default |
|---|---|
| `SIMPLEX_KDBX` / `SIMPLEX_KDBX_KEYFILE` | `$NEXUS_HOME/vault/nexus.kdbx` / `$NEXUS_HOME/secrets/nexus.kdbx.keyx` |
| `SIMPLEX_KDBX_ENTRY` | `nexus-simplex-cli core key` |
| `SIMPLEX_SOCKS` | `127.0.0.1:9050` (empty = clearnet) |
| `SIMPLEX_DATA_DIR` | `~/.var/app/chat.simplex.simplex/data/nexus-core` |
| `SIMPLEX_KEY_SOURCE` | `keepassxc` (type the master password) · `file` (mode-600 key file) · `secret-service` (KeePassXC's group connection — see §12) |
| `SIMPLEX_TMUX_CONF` / `SIMPLEX_FEEDER` | `nexus-simplex-tmux.conf` / `nexus-simplex-keyfeed.py` next to the script |

No path is hard-coded: everything derives from `$HOME`, `$NEXUS_HOME` (default `~/NeXuS`) and `$XDG_*`.

---

## 11. Files and locations

| What | Where |
|---|---|
| Wrapper + help + this README | `~/NeXuS/projects/NeXuS-Simple-X-CLI/` |
| Sealed key pipe | `nexus-simplex-keyfeed.py` (run by the wrapper, never by hand) |
| Private tmux config | `nexus-simplex-tmux.conf` (the core's tmux server loads only this) |
| Bifrost tile page | `web/index.html` → served at `https://127.0.0.1:8443/simplex/` |
| Bifrost tile entry | `NEXUS_APP_SIMPLEX_*` lines in `nexus.env` (prefix, static, start, label, icon — no secrets) |
| Launcher log (tile clicks) | `~/NeXuS/logs/apps/simplex.log` |
| Fossil repo | `~/museum/nexus-simplex-cli.fossil` (also listed in Bifrost `/fossil/`) |
| Reports for this project | `docs/action_report.md` |
| CLI binary | `~/.local/bin/simplex-chat` |
| Archived binaries | `~/NeXuS/archive/simplex-chat/` |
| Core database | `~/.var/app/chat.simplex.simplex/data/nexus-core/nexus_chat.db` + `nexus_agent.db` |
| Desktop's own data | `~/.var/app/chat.simplex.simplex/data/simplex/` (untouched by the wrapper) |
| Wrapper settings | `~/.config/nexus/simplex-cli.conf` |
| Key | KeePassXC `~/NeXuS/vault/nexus.kdbx`, entry `nexus-simplex-cli core key` |
| Design notes | `~/NeXuS/docs/notes/nemesis_stack_notes.md` (SimpleX section) · `nexus-comms-lanes_notes.md` |
| Session-bus login fix | `~/NeXuS/config/system/usr/share/wayland-sessions/nexus-*.desktop` (Fossil `nexus-system-config`) |
| Tasks | Taskwarrior 10 (SimpleX) · 11 (comms lanes) · 8 (darknet over Yggdrasil) |

---

## 12. Next steps

| | Item | State |
|---|---|---|
| 1 | **Install the session-bus login fix** — `cd ~/NeXuS/config/system/usr/share/wayland-sessions` then `doas install -m 644 nexus-*.desktop /usr/share/wayland-sessions/`, log out/in | 🔵 prepared |
| 2 | **Bifrost** — SimpleX tile: unlock window + desktop on click, help page at `/simplex/` | ✅ built + tested; live after `doas rc-service bifrost restart` |
| 2b | **Desktop → Use SOCKS proxy** on (`127.0.0.1:9050`) so the desktop's own connections use Tor | 🔵 your click |
| 2c | **Tor at boot** (`doas rc-update add tor default`) — today it only runs when started by hand | ❓ your call |
| 3 | **Comms lanes** — 5 decisions (broadcast lane, 1:1 with friends, XMPP, RetroShare mail, Briar vs Bitchat) | 🔵 task 11 |
| 4 | **Nemesis identity binding** — core `/address` signed by the npub | 🔴 |
| 5 | **Own SMP + XFTP relays** as `.onion` (official server images), later over Yggdrasil | 🔴 task 10 / 8 |
| 6 | ~~The desktop's own local profile — keep or retire~~ — there is none: the desktop is a window only (§5 step 17) | ✅ resolved |
| 7 | **Group connection — KeePassXC Secret Service** (start without typing): (1) install the session-bus login fix, log in again; (2) KeePassXC → Settings → Secret Service Integration → enable, tick *Confirm when passwords are retrieved by clients*; (3) move the entry into its own group **SimpleX**; Database → Database Settings → Secret Service Integration → expose **only** that group; (4) `SIMPLEX_KEY_SOURCE=secret-service` in `~/.config/nexus/simplex-cli.conf`. Every unlock then pops a KeePassXC confirm naming the program; the key travels encrypted on the bus. Code ready, 🔵 untested until (1)–(3) | optional |
| 7b | **Harden the entry** (GUI): Auto-Type tab → untick *Enable Auto-Type*; Browser Integration tab → tick *Hide this entry from the browser extension* | 🔵 your clicks |
| 7c | **Hardware key** (YubiKey/OnlyKey challenge-response) on `nexus.kdbx` — the vault can't open without it; keepassxc-cli supports it | ❓ if you have one |
| 7d | **"B" — SimpleX under its own user** (`nexus-sx`): its database, memory and tmux socket off-limits to every program running as you; key via a write-only drop box. Do together with the own relays (they get their own users/containers too) | 🅿️ parked 2026-12-13 |
| 7e | **Clipboard** — CopyQ / Wayland clipboard exposure | 🔴 next, task 13 |
| 8 | Register in the official app list (`config/nexus-apps.list`): role `messenger` = Simple-X-CLI \| SimpleX desktop | 🔴 |

---

## 13. Sources

- **Build session notes (2026-12-13)** — sealed key pipe, GitHub, AGPL-3.0 — https://gist.github.com/hackenstacks/8188c1c52547163f4fa60e592dc67f82
- SimpleX CLI docs — https://github.com/simplex-chat/simplex-chat/blob/stable/docs/CLI.md
- Release v7.1.7 — https://github.com/simplex-chat/simplex-chat/releases/tag/v7.1.7
- CI build (GHC 9.6.3) — https://github.com/simplex-chat/simplex-chat/blob/stable/.github/workflows/build.yml
- Link mobile & desktop (v5.4) — https://github.com/simplex-chat/simplex-chat/blob/stable/blog/20231125-simplex-chat-v5-4-link-mobile-desktop-quantum-resistant-better-groups.md
- Chat profiles — https://github.com/simplex-chat/simplex-chat/blob/stable/docs/guide/chat-profiles.md

---

## 14. Team

**Designed by:** HackenStacks
**Coded by:** Claude (Anthropic, Opus 5.5) with HackenStacks
**Contact:** hackenstacks@protonmail.com

*Together Everyone Achieves More — Sane • Simple • Secure • Stealthy • Beautiful*

---

## 15. License

Copyright (C) 2026 HackenStacks — **GNU AGPL v3** (`AGPL-3.0-only`). Full text: [LICENSE](LICENSE); summary for forks: [NOTICE](NOTICE).

**Fully forkable.** Every fork or copy must:

1. **Keep the original license and the original creator** — the LICENSE, NOTICE and copyright lines stay.
2. **Mark its changes** — modified files say what was changed, and when.
3. **Supply the source of its changes** — anyone who receives the program, or uses a modified version over a network, can get the complete source of that version under the same license.
