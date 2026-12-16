# Configuration Guide

The recommended way to edit global settings is the **config app** (`open ~/Applications/NotProtonRPCConfig.app`). It writes the same file described below, shows a live Discord preview, and installs/updates the plugin itself.

Global defaults live in `~/Library/Application Support/notproton/plugins/discord-rpc/config.conf` (`key = value`, applied on next game launch). Installs and updates port existing keys into the latest template: new keys get their defaults, and keys the template no longer knows about are dropped. Per-game Steam UI options and **Launch Options** override `config.conf` for that game only.

## Options

| `config.conf` Key | Launch Option Override | Default | Description |
|---|---|---|---|
| `mode` | `DISCORD_RPC_MODE=...` | `auto` | `auto` (wait 3s, then fallback), `fallback` (Steam presence only), or `native_only` (SDK pipes only). |
| `artwork` | `DISCORD_RPC_ARTWORK=...` | `cover` | `cover` (600x900), `header`, `hero`, `logo`, or `icon`. |
| `subtitle` | `DISCORD_RPC_SUBTITLE="..."` | `Steam via NotProton` | Subtitle under game name (leave empty `subtitle =` to hide). |
| `socket_dir` | `DISCORD_RPC_SOCKET_DIR` | Auto-detected | Custom directory for `discord-ipc-0`. |
| `client_id` | `DISCORD_RPC_CLIENT_ID` | `1508914471433928824` | Custom Discord Application ID for fallback presence. |
| `small_image` | `DISCORD_RPC_SMALL_IMAGE` | Empty (disabled) | Optional small badge image (URL or Discord asset key). |
| `large_image_override` | `DISCORD_RPC_LARGE_IMAGE_OVERRIDE` | Empty (auto Steam art) | Override large artwork with a custom URL or Discord asset key. |
| `small_text` | `DISCORD_RPC_SMALL_TEXT` | Empty | Optional hover tooltip text for `small_image`. |
| `large_text` | `DISCORD_RPC_LARGE_TEXT` | `Steam via CrossOver` | Hover tooltip text for `large_image` (leave empty to hide). |
| `fallback_delay` | `DISCORD_RPC_FALLBACK_DELAY` | `3` | Seconds to wait for native RPC before fallback (`0`–`60`). |
| `show_timer` | `DISCORD_RPC_SHOW_TIMER` | `true` | Set to `false` to hide the elapsed playtime timer. |
| — | `DISCORD_RPC_DISABLE=true` | `false` | Disable the plugin for a single game launch (`1`/`true`). |
| — | `DISCORD_RPC_GAME_NAME="..."` | Auto-detected | Override game title (mods/shortcuts). |
| — | `DISCORD_RPC_STEAM_APPID=N` | Auto-detected | Override Steam AppID for title/art lookup. |

## Launch Option Examples

Set under Steam **Properties** $\rightarrow$ **General** $\rightarrow$ **Launch Options**:

```bash
DISCORD_RPC_MODE=fallback DISCORD_RPC_SUBTITLE="Singleplayer" %command%
DISCORD_RPC_GAME_NAME="Skyrim Together" DISCORD_RPC_STEAM_APPID=489830 %command%
DISCORD_RPC_DISABLE=true %command%
```

> [!TIP]
> **Custom `socket_dir` (only needed for sandboxed/custom Discord clients or `arRPC`):**  
> With your Discord client running, run `lsof -U | grep discord-ipc` to locate `discord-ipc-0` (e.g. `/Users/you/Library/Containers/com.example.DiscordClient/Data/tmp/discord-ipc-0`), then set `socket_dir = /Users/you/Library/Containers/.../Data/tmp` in `config.conf` (or `DISCORD_RPC_SOCKET_DIR="..." %command%`).
