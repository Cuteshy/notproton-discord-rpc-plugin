#!/usr/bin/env bash
set -euo pipefail

DEST_DIR="$HOME/Library/Application Support/notproton/plugins"
PLUGIN_SUBDIR="$DEST_DIR/discord-rpc"
CONF_FILE="$DEST_DIR/discord-rpc.conf"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ACTION="install"
NO_PROMPT=0

usage() {
    cat <<EOF
Usage: ./install.sh [OPTIONS]

Options:
  -r, --reinstall   Remove existing plugin files and reinstall (asks to port or erase config.conf)
  -u, --uninstall   Remove the installed plugin and exit
      --no-prompt   Skip interactive prompts after installation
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

if [ "$ACTION" = "uninstall" ]; then
    echo "==> Uninstalling NotProton Discord Rich Presence Plugin..."
    rm -f "$CONF_FILE"
    rm -rf "$PLUGIN_SUBDIR"
    echo "==> Uninstallation complete."
    exit 0
fi

port_config_conf() {
    local old_conf="$1" template_conf="$2" out_conf="$3"
    if ! command -v python3 >/dev/null 2>&1; then
        cp -f "$old_conf" "$out_conf"
        return 0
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
            [eE]|[eE][rR][aA][sS][eE]) ERASE_CONFIG=1 ;;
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
    if ! command -v clang >/dev/null 2>&1 || ! command -v make >/dev/null 2>&1; then
        echo "Error: clang and make (Xcode Command Line Tools) are required to build from source."
        echo "Run 'xcode-select --install', or download pre-built binaries from GitHub Releases."
        exit 1
    fi

    if ! command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
        echo "Missing dependency: x86_64-w64-mingw32-gcc (mingw-w64) is required to build the Windows pipe helper."
        if command -v brew >/dev/null 2>&1; then
            if [ -t 0 ]; then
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

echo "==> Installing to $DEST_DIR..."
mkdir -p "$PLUGIN_SUBDIR"
if [ -n "$CONFIG_BACKUP" ] && [ -f "$CONFIG_BACKUP" ]; then
    if [ -f "$SRC_DEFAULT_CONFIG" ]; then
        echo "==> Porting existing config.conf to latest format..."
        port_config_conf "$CONFIG_BACKUP" "$SRC_DEFAULT_CONFIG" "$PLUGIN_SUBDIR/config.conf"
        rm -f "$CONFIG_BACKUP"
    else
        mv -f "$CONFIG_BACKUP" "$PLUGIN_SUBDIR/config.conf"
    fi
elif [ -f "$PLUGIN_SUBDIR/config.conf" ] && [ -f "$SRC_DEFAULT_CONFIG" ]; then
    echo "==> Porting existing config.conf to latest format..."
    tmp_port="$(mktemp)"
    port_config_conf "$PLUGIN_SUBDIR/config.conf" "$SRC_DEFAULT_CONFIG" "$tmp_port"
    mv -f "$tmp_port" "$PLUGIN_SUBDIR/config.conf"
fi
cp -f "$SRC_CONF" "$CONF_FILE"
cp -f "$SRC_DYLIB" "$PLUGIN_SUBDIR/discord_bridge.dylib"
cp -f "$SRC_EXE" "$PLUGIN_SUBDIR/notproton-discord.exe"
if [ ! -f "$PLUGIN_SUBDIR/config.conf" ] && [ -f "$SRC_DEFAULT_CONFIG" ]; then
    cp "$SRC_DEFAULT_CONFIG" "$PLUGIN_SUBDIR/config.conf"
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
echo ""
echo "How to use:"
echo "  1. In the NotProton app, click 'Plugins' to verify the plugin is active."
echo "  2. In Steam, right click any game -> Properties -> Compatibility / General."
echo "  3. In the Developer options, turn on 'Discord Rich Presence'."
echo "  4. Launch the game with Discord running on macOS. Your Rich Presence"
echo "     will now automatically display in Discord!"
echo ""
echo "To uninstall at any time:"
echo "  ./install.sh --uninstall"
echo "  (or: rm -rf '$DEST_DIR/discord-rpc*')"
echo "======================================================================"

# Optional interactive cleanup of the cloned repository
if [ -t 0 ] && [ "$NO_PROMPT" -eq 0 ]; then
    echo ""
    read -r -p "Would you like to delete this cloned build directory now? [y/N]: " response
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
