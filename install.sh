#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="$HOME/Library/Application Support/notproton/plugins"
PLUGIN_SUBDIR="$DEST_DIR/discord-rpc"
CONF_FILE="$DEST_DIR/discord-rpc.conf"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APP_NAME="NotProtonRPCConfig.app"
APP_CLI_REL="Contents/MacOS/NotProtonRPCConfig"
APP_BUNDLE_ID="com.notproton.plugin.discord.config"
APP_HOME_DIR="$HOME/Applications"

ACTION="install"
NO_PROMPT=0
LEGACY=0

usage() {
    cat <<EOF
Usage: ./install.sh [OPTIONS]

Options:
  -r, --reinstall   Remove existing plugin files and reinstall (asks to port or erase config.conf)
  -u, --uninstall   Remove the installed plugin and the config app copy, then exit
      --legacy      CLI-only install: do not build, copy, or open the config app
      --no-prompt   Non-interactive: never copy or open the app, never strip quarantine
  -h, --help        Show this help message and exit
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        -u|--uninstall)
            ACTION="uninstall"
            ;;
        -r|--reinstall)
            ACTION="reinstall"
            ;;
        --legacy)
            LEGACY=1
            ;;
        --no-prompt)
            NO_PROMPT=1
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
    shift
done

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

is_quarantined() {
    [ -e "$1" ] || return 1
    xattr "$1" 2>/dev/null | grep -q 'com.apple.quarantine'
}

app_bundle_id() {
    /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

if [ "$ACTION" = "uninstall" ]; then
    echo "==> Uninstalling NotProton Discord Rich Presence Plugin..."
    rm -f "$CONF_FILE"
    rm -rf "$PLUGIN_SUBDIR"

    APP_COPY="$APP_HOME_DIR/$APP_NAME"
    if [ -d "$APP_COPY" ] && [ "$(app_bundle_id "$APP_COPY")" = "$APP_BUNDLE_ID" ]; then
        rm -rf "$APP_COPY"
        echo "==> Removed config app: $APP_COPY"
    fi

    echo "==> Uninstallation complete."
    exit 0
fi

port_config_conf() {
    local old_conf="$1" template_conf="$2" out_conf="$3"
    if ! has_cmd python3; then
        return 1
    fi
    python3 - "$old_conf" "$template_conf" "$out_conf" <<'PYEOF'
import re, sys

old_path, tpl_path, out_path = sys.argv[1:4]
vals = {}
with open(old_path, "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        s = raw.strip()
        if not s or s.startswith("#") or s.startswith(";") or "=" not in s:
            continue
        k, v = s.split("=", 1)
        k, v = k.strip(), v.strip()
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        vals[k] = v

out_lines = []
with open(tpl_path, "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        m = re.match(r"^\s*(?:#\s*)?([a-zA-Z0-9_]+)\s*=", raw)
        if m and m.group(1) in vals:
            k = m.group(1)
            v = vals[k]
            out_lines.append(f"{k} = {v}\n" if v != "" else f"{k} =\n")
        else:
            out_lines.append(raw)

with open(out_path, "w", encoding="utf-8") as f:
    f.writelines(out_lines)
PYEOF
}

# Port an old config into the latest template. Prefers the config app so both
# the GUI and the installer share one implementation; python3 and a plain copy
# are fallbacks that never destroy the old file.
port_config() {
    local old_conf="$1" template_conf="$2" out_conf="$3"
    if [ -n "${APP_SRC:-}" ] && [ "$LEGACY" -eq 0 ] && [ -x "$APP_SRC/$APP_CLI_REL" ]; then
        if "$APP_SRC/$APP_CLI_REL" --port-config "$old_conf" "$template_conf" "$out_conf"; then
            return 0
        fi
        echo "warning: config app porting failed; falling back..." >&2
    fi
    if port_config_conf "$old_conf" "$template_conf" "$out_conf"; then
        return 0
    fi
    echo "warning: could not port config.conf; keeping existing settings verbatim." >&2
    cp -f "$old_conf" "$out_conf"
    return 1
}

IS_UPDATE=0
CONFIG_BACKUP=""
if [ "$ACTION" = "install" ] && { [ -f "$CONF_FILE" ] || [ -d "$PLUGIN_SUBDIR" ]; }; then
    IS_UPDATE=1
    echo "==> Existing installation detected in $DEST_DIR."
    if [ -t 0 ] && [ "$NO_PROMPT" -eq 0 ]; then
        read -r -p "Update existing plugin (config.conf settings will be ported)? [Y/n]: " upd_resp
        case "$upd_resp" in
            [nN]|[nN][oO])
                echo "Aborted."
                exit 0
                ;;
        esac
    fi
elif [ "$ACTION" = "reinstall" ]; then
    ERASE_CONFIG=0
    if [ -f "$PLUGIN_SUBDIR/config.conf" ] && [ -t 0 ] && [ "$NO_PROMPT" -eq 0 ]; then
        read -r -p "Existing config.conf found: [P]ort settings to new format or [E]rase to defaults? [P/e]: " cfg_resp
        case "$cfg_resp" in
            [eE]|[eE][rR][eE][aA][sS][eE]) ERASE_CONFIG=1 ;;
        esac
    fi
    if [ -f "$PLUGIN_SUBDIR/config.conf" ] && [ "$ERASE_CONFIG" -eq 0 ]; then
        CONFIG_BACKUP="$(mktemp)"
        cp -f "$PLUGIN_SUBDIR/config.conf" "$CONFIG_BACKUP"
    fi
    echo "==> Removing existing plugin before reinstalling..."
    rm -f "$CONF_FILE"
    rm -rf "$PLUGIN_SUBDIR"
fi

# Detect release archive layout vs. source repository layout
if [ -f "$SCRIPT_DIR/discord-rpc/discord_bridge.dylib" ] && \
   [ -f "$SCRIPT_DIR/discord-rpc/notproton-discord.exe" ] && \
   [ -f "$SCRIPT_DIR/discord-rpc.conf" ] && \
   [ ! -f "$SCRIPT_DIR/Makefile" ]; then
    SRC_CONF="$SCRIPT_DIR/discord-rpc.conf"
    SRC_DYLIB="$SCRIPT_DIR/discord-rpc/discord_bridge.dylib"
    SRC_EXE="$SCRIPT_DIR/discord-rpc/notproton-discord.exe"
    SRC_DEFAULT_CONFIG="$SCRIPT_DIR/discord-rpc/config.conf"
else
    if [ ! -f "$SCRIPT_DIR/Makefile" ]; then
        echo "Error: Neither pre-built release binaries nor Makefile were found in $SCRIPT_DIR."
        exit 1
    fi

    echo "==> Checking build dependencies..."
    if ! has_cmd clang || ! has_cmd make; then
        echo "Error: clang and make (Xcode Command Line Tools) are required to build from source."
        echo "Run 'xcode-select --install', or download pre-built binaries from GitHub Releases."
        exit 1
    fi

    if ! has_cmd x86_64-w64-mingw32-gcc; then
        echo "Missing dependency: x86_64-w64-mingw32-gcc (mingw-w64) is required to build the Windows pipe helper."
        if has_cmd brew; then
            if [ -t 0 ] && [ "$NO_PROMPT" -eq 0 ]; then
                read -r -p "Install mingw-w64 via Homebrew now (brew install mingw-w64)? [y/N]: " brew_resp
                case "$brew_resp" in
                    [yY][eE][sS]|[yY])
                        brew install mingw-w64
                        ;;
                    *)
                        echo "Aborted. You can install mingw-w64 manually or download pre-built binaries from Releases."
                        exit 1
                        ;;
                esac
            else
                echo "Please run: brew install mingw-w64"
                exit 1
            fi
        else
            echo "Homebrew (brew) was not found on this Mac."
            echo "Either install Homebrew (https://brew.sh) and run 'brew install mingw-w64',"
            echo "or download the pre-built notproton-discord-rpc-plugin.zip from GitHub Releases (no compiler needed)."
            exit 1
        fi
    fi

    echo "==> Building NotProton Discord Rich Presence Plugin..."
    make -C "$SCRIPT_DIR" all
    SRC_CONF="$SCRIPT_DIR/plugin/discord-rpc.conf"
    SRC_DYLIB="$SCRIPT_DIR/build/discord_bridge.dylib"
    SRC_EXE="$SCRIPT_DIR/build/notproton-discord.exe"
    SRC_DEFAULT_CONFIG="$SCRIPT_DIR/plugin/config.conf"
fi

# Resolve the config app before porting so its CLI can be used as the porting
# implementation. Building the app is best-effort: the plugin install must
# still succeed without a Swift toolchain.
APP_SRC=""
if [ "$LEGACY" -eq 0 ]; then
    if [ -d "$SCRIPT_DIR/$APP_NAME" ]; then
        APP_SRC="$SCRIPT_DIR/$APP_NAME"
    elif [ -f "$SCRIPT_DIR/Makefile" ]; then
        if has_cmd swiftc; then
            echo "==> Building config app..."
            if make -C "$SCRIPT_DIR" config-ui; then
                APP_SRC="$SCRIPT_DIR/build/$APP_NAME"
            else
                echo "warning: config app build failed; continuing without it." >&2
            fi
        else
            echo "warning: swiftc (Xcode Command Line Tools) not found; skipping the config app."
            echo "         Run 'xcode-select --install' and re-run install.sh to get the app."
        fi
    fi
fi

echo "==> Installing to $DEST_DIR..."
mkdir -p "$PLUGIN_SUBDIR"
if [ -n "$CONFIG_BACKUP" ] && [ -f "$CONFIG_BACKUP" ]; then
    if [ -f "$SRC_DEFAULT_CONFIG" ]; then
        echo "==> Porting existing config.conf to latest format..."
        port_config "$CONFIG_BACKUP" "$SRC_DEFAULT_CONFIG" "$PLUGIN_SUBDIR/config.conf" || true
        rm -f "$CONFIG_BACKUP"
    else
        mv -f "$CONFIG_BACKUP" "$PLUGIN_SUBDIR/config.conf"
    fi
elif [ -f "$PLUGIN_SUBDIR/config.conf" ] && [ -f "$SRC_DEFAULT_CONFIG" ]; then
    echo "==> Porting existing config.conf to latest format..."
    tmp_port="$(mktemp)"
    port_config "$PLUGIN_SUBDIR/config.conf" "$SRC_DEFAULT_CONFIG" "$tmp_port" || true
    mv -f "$tmp_port" "$PLUGIN_SUBDIR/config.conf"
fi
cp -f "$SRC_CONF" "$CONF_FILE"
cp -f "$SRC_DYLIB" "$PLUGIN_SUBDIR/discord_bridge.dylib"
cp -f "$SRC_EXE" "$PLUGIN_SUBDIR/notproton-discord.exe"
if [ ! -f "$PLUGIN_SUBDIR/config.conf" ] && [ -f "$SRC_DEFAULT_CONFIG" ]; then
    cp "$SRC_DEFAULT_CONFIG" "$PLUGIN_SUBDIR/config.conf"
fi

# Offer to place the app in ~/Applications. Default is yes; --no-prompt never
# writes outside the plugin directory.
APP_FINAL=""
if [ -n "$APP_SRC" ]; then
    if [ "$NO_PROMPT" -eq 1 ]; then
        APP_FINAL="$APP_SRC"
        echo "==> Config app at $APP_SRC (not copied; rerun without --no-prompt to install it)."
    else
        do_copy=1
        if [ -t 0 ]; then
            read -r -p "Install the config app to ~/Applications? [Y/n]: " app_resp
            case "$app_resp" in
                [nN]|[nN][oO]) do_copy=0 ;;
            esac
        fi
        if [ "$do_copy" -eq 1 ]; then
            mkdir -p "$APP_HOME_DIR"
            APP_FINAL="$APP_HOME_DIR/$APP_NAME"
            tmp_app="$APP_HOME_DIR/.$APP_NAME.new"
            rm -rf "$tmp_app"
            if cp -R "$APP_SRC" "$tmp_app"; then
                rm -rf "$APP_FINAL"
                mv "$tmp_app" "$APP_FINAL"
                echo "==> Installed config app: $APP_FINAL"
            else
                rm -rf "$tmp_app"
                echo "warning: could not copy the config app; it stays at $APP_SRC." >&2
                APP_FINAL="$APP_SRC"
            fi
        else
            APP_FINAL="$APP_SRC"
            echo "==> Keeping the config app at $APP_SRC."
        fi
    fi
fi

# Strip Gatekeeper quarantine when files came from a downloaded release.
# Locally built files are never quarantined. No sudo needed.
if [ "$LEGACY" -eq 0 ]; then
    if is_quarantined "$PLUGIN_SUBDIR" || { [ -n "$APP_FINAL" ] && is_quarantined "$APP_FINAL"; }; then
        if [ "$NO_PROMPT" -eq 1 ]; then
            echo "==> Quarantined files detected. Run these to launch the app/binaries (no sudo needed):"
            echo "      xattr -dr com.apple.quarantine \"$PLUGIN_SUBDIR\""
            if [ -n "$APP_FINAL" ]; then
                echo "      xattr -dr com.apple.quarantine \"$APP_FINAL\""
            fi
        else
            do_strip=1
            if [ -t 0 ]; then
                read -r -p "Downloaded files are quarantined by macOS. Remove the flag now? (No sudo; same as right-click > Open.) [Y/n]: " strip_resp
                case "$strip_resp" in
                    [nN]|[nN][oO]) do_strip=0 ;;
                esac
            fi
            if [ "$do_strip" -eq 1 ]; then
                xattr -dr com.apple.quarantine "$PLUGIN_SUBDIR" 2>/dev/null || true
                if [ -n "$APP_FINAL" ]; then
                    xattr -dr com.apple.quarantine "$APP_FINAL" 2>/dev/null || true
                fi
                echo "==> Removed quarantine flags."
            else
                echo "==> Left quarantine flags in place. To remove them later:"
                echo "      xattr -dr com.apple.quarantine \"$PLUGIN_SUBDIR\""
                if [ -n "$APP_FINAL" ]; then
                    echo "      xattr -dr com.apple.quarantine \"$APP_FINAL\""
                fi
            fi
        fi
    fi
fi

echo ""
echo "======================================================================"
if [ "$IS_UPDATE" -eq 1 ]; then
    echo "  NotProton Discord Rich Presence Plugin Updated Successfully!"
else
    echo "  NotProton Discord Rich Presence Plugin Installed Successfully!"
fi
echo "======================================================================"
echo "Installed components:"
echo "  - Plugin Config: $CONF_FILE"
echo "  - macOS Bridge:  $PLUGIN_SUBDIR/discord_bridge.dylib"
echo "  - Windows Pipe:  $PLUGIN_SUBDIR/notproton-discord.exe"
if [ -n "$APP_FINAL" ]; then
    echo "  - Config App:    $APP_FINAL"
fi
echo ""
echo "How to use:"
echo "  1. In the NotProton app, click 'Plugins' to verify the plugin is active."
echo "  2. In Steam, right click any game -> Properties -> Compatibility / General."
echo "  3. In the Developer options, turn on 'Discord Rich Presence'."
echo "  4. Launch the game with Discord running on macOS. Your Rich Presence"
echo "     will now automatically display in Discord!"
if [ -n "$APP_FINAL" ]; then
    echo ""
    echo "Global settings (mode, artwork, badges) can be edited in the config app:"
    echo "  open \"$APP_FINAL\""
fi
echo ""
echo "To uninstall at any time:"
echo "  ./install.sh --uninstall"
echo "  (or: rm -rf '$DEST_DIR/discord-rpc*')"
echo "======================================================================"

# Optional: open the app (interactive only, and only if it still exists).
if [ "$LEGACY" -eq 0 ] && [ "$NO_PROMPT" -eq 0 ] && [ -n "$APP_FINAL" ] && \
   [ -x "$APP_FINAL/$APP_CLI_REL" ] && [ -t 0 ]; then
    read -r -p "Open the config app now? [Y/n]: " open_resp
    case "$open_resp" in
        [nN]|[nN][oO]) ;;
        *) open "$APP_FINAL" ;;
    esac
fi

# Optional cleanup of the cloned repository. Deleting it also deletes the app
# if the copy in ~/Applications was declined, so warn explicitly.
if [ -t 0 ] && [ "$NO_PROMPT" -eq 0 ]; then
    echo ""
    if [ -n "$APP_SRC" ] && [ "$APP_FINAL" = "$APP_SRC" ]; then
        echo "warning: the config app only exists inside this folder; deleting the folder removes the app."
    fi
    read -r -p "Delete this cloned build directory? [y/N]: " response
    case "$response" in
        [yY][eE][sS]|[yY])
            # Strict safety checks before deletion
            if [ -n "$SCRIPT_DIR" ] && \
               [ "$SCRIPT_DIR" != "/" ] && \
               [ "$SCRIPT_DIR" != "$HOME" ] && \
               [ -d "$SCRIPT_DIR/.git" ] && \
               [ -f "$SCRIPT_DIR/install.sh" ]; then
                echo "==> Cleaning up build directory ($SCRIPT_DIR)..."
                cd "$HOME"
                rm -rf "$SCRIPT_DIR"
                echo "==> Cleaned up. Installation remains active in $DEST_DIR."
            fi
            ;;
        *)
            ;;
    esac
fi
