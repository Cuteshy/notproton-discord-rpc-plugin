# notproton-discord-rpc-plugin

A plugin for [NotProton](https://github.com/NotProtonNot/NotProton) (v1.3+) that bridges Discord game presence from Wine to the macOS Discord desktop client as well as a beautiful fallback mode. Uses no separate helper sessions/binaries, everything is handled automatically.

<img src="assets/preview.png" alt="Discord Rich Presence Preview" width="300" />

> `small_image`/badge and `subtitle` can be configured or omitted.

> Fallback mode only, games with native discord SDK integration will use pipe bridge as normal(identical to native)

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
- **Automatic Fallback mode**: If a game doesn't use native Discord RPC within 3 seconds, the plugin automatically displays its title, cover art, and playtime from your Steam library (including external drives and non-Steam shortcuts), just a standard classy Discord presence(which you can absolutely configure). If the game connects natively later, fallback stops automatically and native is pushed instead. There were some issues with external launchers but it seems to be fixed(or at least fixed for all the games I tested)

> **Why IPC brodcast is used for fallback mode instead of making discord recognise the game exe like on Windows**  
> Discord's macOS scanner (`DiscordGameUtils`) polls `proc_pidinfo` and `NSWorkspace` to match running binaries against its database. NotProton sets LSUIElement to true and names the process `wine` to keep helper windows out of the mac dock and causes discord to ignore `LSUIElement` background agents and no game is detected. Because `wine` isn't a recognized game binary, fallback presence pushes an RPC activity frame over Discord's IPC socket rather than triggering local process detection.

> [!IMPORTANT]
> Thus, note that discord will not understand the activity as a known game when using fallback as it is simply just a decorated rich presence from a Discord Application. This is a known problem and impractical to fix when LSUIELEMENT = true. (unless you want to use a .exe spoofer which is outside the scope of this project and is undesirable and also likely a violation of Discord TOS under "Restrictions on your use of Discord’s services")

## Requirements

- macOS 14.0+
- NotProton v1.3.0+
- CrossOver 26.3+ or CrossOver Preview (tested with `20261111` FEX - ARM64)
- Rosetta 2 or FEX (ARM64)
- Discord for Mac (also tested with Sunbird / Discord Phoenix)
- Basically everything NotProton requires
- `clang` and `mingw-w64` (only required when building from source)

## Installation

### From Source (Quick Install or Update)

Clone to your home directory and run the installer:

```bash
cd ~ && git clone https://github.com/DevTheCoder-py/notproton-discord-rpc-plugin.git && cd notproton-discord-rpc-plugin && ./install.sh
```

All plugin files are copied directly into `~/Library/Application Support/notproton/plugins/`. Once the installer finishes, it will offer to delete the cloned build folder for you (or you can safely delete it manually).

### Pre-built Binaries

1. Download `notproton-discord-rpc-plugin.zip` from Releases.
2. Extract the archive and copy the files to your NotProton plugins directory:

```text
~/Library/Application Support/notproton/plugins/
  ├── discord-rpc.conf
  └── discord-rpc/
      ├── config.conf
      ├── discord_bridge.dylib
      └── notproton-discord.exe
```

If macOS Gatekeeper flags pre-built binaries downloaded via browser, remove the quarantine attribute:

```bash
xattr -dr com.apple.quarantine ~/Library/Application\ Support/notproton/plugins/discord-rpc/
```

## Configuration

1. In NotProton, verify that `Discord Rich Presence` appears under **Plugins**.
2. In Steam, open game **Properties** $\rightarrow$ **Compatibility** / **General**.
3. Under **Developer**, enable **Discord Rich Presence** (and pick **Presence mode** / **Cover art style** directly in the UI).

<img src="assets/steamui.png" alt="Steam Developer Options" width="420" />

For global `config.conf` keys, custom badges/artwork, and per-game Launch Options, see the **[Configuration Guide](CONFIGURING.md)**.

## Uninstallation

```bash
rm -rf ~/Library/Application\ Support/notproton/plugins/discord-rpc*
```

---

## Contributing

Contributions are very welcome. Just make a sane PR(no 200+ line change) and I'll review it and merge if appropriate.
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
