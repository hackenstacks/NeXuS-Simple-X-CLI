# nexus-simplex-cli.sh — help

NeXuS Simple-X-CLI: the SimpleX chat **core**, headless, running inside the SimpleX Flatpak runtime.
The SimpleX desktop links to it as a window ("Link a mobile"). Full story and how-to: `README.md`.

```
nexus-simplex-cli.sh <command>
```

| Command | What it does |
|---|---|
| `init "<name>"` | **First time only.** Creates the core's profile (`<name>` = what contacts see) and encrypts its database with the key from KeePassXC — through the sealed pipe. Asks for your KeePassXC master password **twice** (find the entry, read the key). Checks the file really is encrypted. Saves the entry's path to `~/.config/nexus/simplex-cli.conf`. |
| `start` | Starts the core over Tor in a private tmux session. The core's **own window** opens: type your KeePassXC master password there; it closes itself when the core is up. Refuses if Tor is closed, or if the snoop check finds anyone watching. |
| `stop` | Sends `/q`, waits up to 15 s, closes the session. |
| `status` | CLI + desktop versions, database (encrypted?), key source, Tor, core running?, last link. |
| `attach` | Opens the core's own chat screen. Detach: your tmux prefix (Ctrl-a), then `d`. |
| `tail [N]` | Last N lines of the core's screen (default 20). |
| `send "/cmd"` | Runs one SimpleX command on the core and prints the answer. |
| `pair [png]` | Links the desktop: reads the QR code from the newest screenshot in `~/NeXuS/vault/screenshots` (or the PNG you give), connects, prints the **session code**. |
| `verify` | After you compared the session code with the desktop: confirms the link. |
| `links` / `unlink <id>` | List linked desktops / remove one. |
| `launch` | **What the Bifrost tile runs.** Core down → opens a terminal window to unlock it (type your KeePassXC master password there); no core yet → a first-time-setup window; then starts the desktop. Safe to run twice. Finds the graphical session on its own (works from Bifrost, which has no display). Never pairs or verifies. |
| `desktop` | Starts the SimpleX desktop inside the graphical session (display + session bus found on its own, so notifications work even before the login fix). |
| `update [tag]` | Installs the official CLI release: SHA-256 checked against GitHub's digest **and** the release notes; the old binary is archived (`~/NeXuS/archive/simplex-chat/`, name = version + hash). |
| `version` | CLI version. |

## Pairing the desktop (every new link)
1. Desktop → **Settings → Link a mobile** → press **Print Screen** right away (the link lives ~1 minute).
2. `nexus-simplex-cli.sh pair` → it prints a session code.
3. Compare it with the code on the desktop. Same → `nexus-simplex-cli.sh verify`. Different → `nexus-simplex-cli.sh send '/stop remote ctrl'`.

## The sealed key pipe
`nexus-simplex-keyfeed.py` (next to this script, run by it — never by hand) is the core pane's program. It runs
`keepassxc-cli` into a pipe only it holds and types the key straight into the CLI's own private terminal. The key
never goes through tmux, the screen, a command line, the environment or the disk. Right before the key moves it
checks quietly that nobody else holds either terminal and nobody is tracing; if someone is, the key is not sent
and the core stops — nothing else is locked. The core's tmux server loads only `nexus-simplex-tmux.conf`
(no plugins, hooks or clipboard).

## Bifrost tile
The **SimpleX** tile (`/launch/SIMPLEX`) runs `nexus-simplex-cli.sh launch`, then shows the help page at `/simplex/` (this project's `web/` folder).
Its light is always green: SimpleX has no web port for Bifrost to check, so every click runs the launcher (a second click within 20 s is ignored).
Bifrost never sees the key. Launcher output: `~/NeXuS/logs/apps/simplex.log`.

## Settings (environment, or `~/.config/nexus/simplex-cli.conf`)
| Variable | Default | Meaning |
|---|---|---|
| `SIMPLEX_KEY_SOURCE` | `keepassxc` | `keepassxc` (type the master password) · `file` · `secret-service` (KeePassXC group connection; needs the session bus) |
| `SIMPLEX_TMUX_CONF` | `nexus-simplex-tmux.conf` next to the script | the private tmux server's only config |
| `SIMPLEX_FEEDER` | `nexus-simplex-keyfeed.py` next to the script | the sealed key pipe |
| `SIMPLEX_KDBX` | `$NEXUS_HOME/vault/nexus.kdbx` | KeePassXC vault |
| `SIMPLEX_KDBX_KEYFILE` | `$NEXUS_HOME/secrets/nexus.kdbx.keyx` | vault key file (empty = none) |
| `SIMPLEX_KDBX_ENTRY` | `nexus-simplex-cli core key` | entry title, or full path `/Group/title` |
| `SIMPLEX_KEY_FILE` | `~/.config/nexus/secrets/simplex-core.key` | key file when `SIMPLEX_KEY_SOURCE=file` (mode 600) |
| `SIMPLEX_SOCKS` | `127.0.0.1:9050` | Tor SOCKS; **empty = direct (clearnet)** |
| `SIMPLEX_ALLOW_NO_TOR` | `0` | `1` = start even if Tor is closed (local-only work) |
| `SIMPLEX_DATA_DIR` | `~/.var/app/chat.simplex.simplex/data/nexus-core` | core database folder |
| `SIMPLEX_CLI_BIN` | `~/.local/bin/simplex-chat` | the CLI binary |
| `SIMPLEX_TMUX_SOCKET` / `SIMPLEX_SESSION` | `nexus-simplex` / `core` | private tmux server + session |
| `SIMPLEX_SCREENSHOT_DIR` | `$NEXUS_HOME/vault/screenshots` | where `pair` looks for the QR |
| `SIMPLEX_ARCHIVE_DIR` | `$NEXUS_HOME/archive/simplex-chat` | old binaries |
| `SIMPLEX_LOG_DIR` | `$NEXUS_HOME/logs/apps` | `simplex-desktop.log` (desktop output; `desktop`/`launch` show its tail if it fails to start) |
| `SIMPLEX_ASSET` | `simplex-chat-ubuntu-24_04-x86_64` | release file `update` installs |

## Needs
flatpak + `chat.simplex.simplex`, tmux (≥ 3.3), keepassxc-cli, Tor (SOCKS :9050), python3 (the key pipe; + OpenCV for `pair`), curl + jq (`update`), nc, footclient/foot (or qterminal) for `launch`, secret-tool (only for `secret-service`).

---
*Designed by HackenStacks · coded by Claude with HackenStacks · hackenstacks@protonmail.com · License: AGPL-3.0 (LICENSE, NOTICE)*
