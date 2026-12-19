# notproton-discord-rpc-plugin

Bridges Discord game presence from Wine to the macOS Discord client on NotProton v1.3+, with fallback presence for games that don't support native RPC. One build covers Rosetta 2 and FEX/ARM64, no separate helper session, and any client exposing a Discord IPC socket works (tested: Sunbird, Discord Phoenix). A small GUI writes the config but is optional(simple key text-based editing is supported); the plugin alone is about 330 KB.

<img src="assets/preview.png" alt="Discord Rich Presence Preview" width="300" />

> `small_image`/badge and `subtitle` can be configured or omitted. Cover art sizes can also be changed. (E.g instead of a clipped box art use the title logo which fits cleanly into discord rpc.) Though I prefer the look of cover art for most games so that's why its the default.

> This is fallback preview, games with native discord SDK integration will use pipe bridge as normal(identical to native) when set to auto(or native only if you only want that)

## Overview

```text
Wine Prefix (Windows)
  Game Process
      │
      │ (\\.\pipe\discord-ipc-0..9)
      ▼
  notproton-discord.exe
      │
      │ Loopback TCP (127.0.0.1)
      ▼
macOS Host
  discord_bridge.dylib
      │
      │ UNIX Domain Socket ($TMPDIR/discord-ipc-0)
      ▼
  Discord Mac Client
```

Windows games communicate with Discord over Win32 named pipes (`\\.\pipe\discord-ipc-0` through `9`), while Discord's client on macOS listens on a UNIX domain socket which are not bridged by wine by default

This plugin handles game presence through two paths:

- **Native Game RPC**: For games with built-in Discord Rich Presence, the plugin forwards their live status directly to the macOS Discord client.
- **Automatic Fallback mode**: If a game doesn't use native Discord RPC within 3 seconds, the plugin automatically displays its title, cover art, and playtime from your Steam library (including external drives and non-Steam shortcuts), just a standard classy Discord presence(which you can absolutely configure). If the game starts sending native RPC later, fallback pauses and native is pushed instead; it resumes if that native connection drops. There were some issues with external launchers but it seems to be fixed(or at least fixed for all the games I tested)

> **Why IPC brodcast is used for fallback mode instead of making discord recognise the game exe like on Windows**  
> Discord's macOS scanner (`DiscordGameUtils`) polls `proc_pidinfo` and `NSWorkspace` to match running binaries against its database. NotProton sets LSUIElement to true and names the process `wine` to keep helper windows out of the mac dock and causes discord to ignore `LSUIElement` background agents and no game is detected. Because `wine` isn't a recognized game binary, fallback presence pushes an RPC activity frame over Discord's IPC socket rather than triggering local process detection.

> [!IMPORTANT]
> Thus, note that discord will not understand the activity as a known game when using fallback as it is simply just a decorated rich presence from a Discord Application. This is a known problem and impractical to fix when LSUIELEMENT = true. (unless you want to use a .exe spoofer which is outside the scope of this project and is undesirable and also likely a violation of Discord TOS under "Restrictions on your use of Discord’s services")

## Requirements

- macOS 14.0+
- NotProton v1.3.0+
- CrossOver 26.3+ or CrossOver Preview (tested with `20261111` FEX - ARM64)
- Rosetta 2 or FEX (ARM64) — the release is universal, so it's the same download either way
- Discord for Mac (also tested with Sunbird / Discord Phoenix)
- Basically everything NotProton requires

Source installs only (the pre-built app needs no compilers):

- Xcode Command Line Tools — `xcode-select --install` (builds the plugin and config app)
- `mingw-w64` — `brew install mingw-w64` (builds the Windows helper)

Runtime overhead is negligible: in testing, the helper used ~5.6 MB of resident memory (RSS) and ~0.1% CPU while a fallback card was active, and it exits with the game.

## Installation

### Pre-built

 **Install with the app (recommended for non-technical users):** Download [NotProtonRPCConfig.app.zip](https://github.com/DevTheCoder-py/notproton-discord-rpc-plugin/releases/latest/download/NotProtonRPCConfig.app.zip), drag the app to `~/Applications`, open it, and click **Install Plugin**. It pulls the plugin binaries and config files from the latest release, so this needs internet. If macOS blocks see  [Troubleshooting](#troubleshooting).

### From source

Builds the plugin and the config app locally. Locally built files are never quarantined by macOS, so there are no Gatekeeper prompts. Thus, security conscious users may prefer this.

```bash
cd ~ && git clone https://github.com/DevTheCoder-py/notproton-discord-rpc-plugin.git && cd notproton-discord-rpc-plugin && ./install.sh
```

The installer:

1. If an existing install is found, offers to update it and ports `config.conf` to the latest format (new keys get defaults, unknown keys are dropped).
2. Builds the plugin binaries.
3. Builds the config app (`build/NotProtonRPCConfig.app`) and offers to copy it to `~/Applications` (default yes).
4. Offers to open the config app.
5. Offers to delete the cloned folder.

> [!NOTE]
> If you decline the `~/Applications` copy, the app only exists inside the clone — deleting the clone deletes the app. The installer warns about this before cleanup.
> Also, app install is completely optional. Append `--legacy` flag to ./install.sh if you are a minimalist or are okay with the default config.

Flags:

| Flag | Behavior |
|---|---|
| `./install.sh --reinstall` | Reinstall from scratch; prompts to port or erase `config.conf`. |
| `./install.sh --uninstall` | Remove the plugin files and the `~/Applications` copy of the config app. |
| `./install.sh --legacy` | CLI-only install: do not build, copy, or open the config app. |
| `./install.sh --no-prompt` | Non-interactive: installs plugin files and builds the app in source installs, but never copies/opens it and never clears quarantine. |

### Updating

Click **Update Plugin** in the config app (source installs can also run `./install.sh` again). It checks the latest release, verifies the published checksums, and skips the download entirely if your installed binaries already match. When there is a new build, your `config.conf` is ported into the latest template instead of being overwritten(comments are overwritten tho), and quarantine is cleared on the installed copies.

Changes apply on the next game launch.

## Configuration

<img src="assets/configui.png" alt="Config app showing the General tab and live Discord preview" width="640" />

You need not touch this at all. Installs come with sensible defaults, so you can launch a game right after installing. When you do want to change something like default artwork style, subtitle, badge, timer simply open the config app and change it there; it writes `config.conf` for you. Note that if your purpose is for a game by game basis, using steam launch overrides is recommended. 

- Open the config app (`open ~/Applications/NotProtonRPCConfig.app`, or the path the installer printed if you declined the copy). **General** covers the stuff most people touch (presence mode, cover art style, subtitle, badge/artwork overrides) with a live Discord preview. **Advanced** has tooltips, fallback delay, the timer toggle, custom client ID, and socket directory.
- In NotProton, verify that `Discord Rich Presence` appears under **Plugins**.
- In Steam, open game **Properties** $\rightarrow$ **Compatibility** / **General**.
- Under **Developer**, enable **Discord Rich Presence** (leaving **Presence mode** / **Cover art style** on **Default** uses the app's global settings; picking another option overrides it per game).

<img src="assets/steamui.png" alt="Steam Developer Options" width="420" />

Updates port your existing settings into the latest format. For raw keys, per-game overrides, and Launch Options, see the **[Configuration Guide](CONFIGURING.md)**.

## Uninstallation

```bash
./install.sh --uninstall
```

This removes the plugin files and the `~/Applications/NotProtonRPCConfig.app` copy (only if it is this app, verified by bundle identifier). To remove things manually:

```bash
rm -rf ~/Library/Application\ Support/notproton/plugins/discord-rpc*
rm -rf ~/Applications/NotProtonRPCConfig.app
```

## Troubleshooting

**"The app is damaged" / "cannot be opened" after downloading the release zip.** The app is ad-hoc signed but not notarized, so macOS quarantines it. Clear the flag on the actual app path (no `sudo` needed):

```bash
xattr -dr com.apple.quarantine "/path/to/NotProtonRPCConfig.app"
```

Alternatively, use **System Settings → Privacy & Security → Open Anyway**. Locally built apps have no quarantine flag and never require this. 

**"I deleted the clone and the config app disappeared."** The app only lives in `~/Applications` if you accepted the copy prompt. Re-clone and run `./install.sh`, and accept the copy this time (or copy the app out before deleting the folder).

**`install.sh` warns that `swiftc` is missing.** The plugin still installs, but the config app is skipped. Run `xcode-select --install`, then re-run `./install.sh`. The installer can also fall back to an existing `python3` for config porting.

**Config edits don't show up in-game.** Changes apply on the next game launch; no Steam restart is needed.

## License

GPL-3.0 — see [LICENSE](LICENSE).

---

## Contributing

Contributions are very welcome. Send a PR, I'll review it and merge if appropriate. Please test on your own machine first.
Please report any issues you have when using it. Even positive reports are appreciated (especially on different CrossOver versions)

---

## Acknowledgements

- Based on initial named-pipe bridge research and prototypes by [sn0wst0rm](https://github.com/sn0wst0rm) ([`sn0wst0rm/NotProton` (feat/discord-rich-presence)](https://github.com/sn0wst0rm/NotProton/tree/feat/discord-rich-presence)).
- Built for the [NotProton](https://github.com/NotProtonNot/NotProton).
- NotProton forks patched to use different runners(i.e NOT CrossOver) are unsupported and discouraged. Please [buy CrossOver](https://www.codeweavers.com/store)

---

## Disclaimer

Code implementation and debugging were AI-assisted(Especially ones written in C), while all project documentation, specifications, and architecture design were thoroughly written or reviewed and maintained by me. Hermetic tests are used and vetted to ensure reliability across many edge cases and possible shortcomings. I also use reproducible and verifiable builds to ensure utmost safety and minimal danger in the event of failure.

Verified on an M1 Mac mini and M4 MacBook Air across Rosetta 2, CrossOver `20261111` FEX - ARM64 (NotProton `1.3.0`), and Sunbird (Discord Phoenix) and regular discord client. Please create an issue if something goes wrong on your end.
