#!/usr/bin/env python3
"""Verifies the Swift config porting CLI used by install.sh.

The app's `--port-config` mode is the single source of truth for porting
`config.conf`; install.sh's Python fallback must produce the same results.
This test locks the contract with expected fixtures.
"""
import subprocess
import sys
import tempfile
from pathlib import Path

CLI = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/NotProtonRPCConfig.app/Contents/MacOS/NotProtonRPCConfig")

TEMPLATE = """# Global configuration

# Presence mode: auto, fallback, or native_only
# mode = auto

# Subtitle shown under the game name.
subtitle = Steam via NotProton

# Optional custom client ID
# client_id =

# Optional small badge image
small_image =

# Seconds to wait before fallback
# fallback_delay = 3

# Set to false to hide the elapsed playtime timer
# show_timer = true
"""


def run_cli(old_text, template_text):
    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)
        old = tmpdir / "old.conf"
        template = tmpdir / "template.conf"
        output = tmpdir / "nested/out.conf"
        old.write_bytes(old_text if isinstance(old_text, bytes) else old_text.encode())
        template.write_text(template_text)
        result = subprocess.run(
            [str(CLI), "--port-config", str(old), str(template), str(output)],
            capture_output=True,
        )
        return result, (output.read_text() if output.exists() else None)


def expect(name, old, expected):
    result, output = run_cli(old, TEMPLATE)
    if result.returncode != 0:
        raise AssertionError(f"{name}: CLI exited {result.returncode}: {result.stderr.decode()}")
    if output != expected:
        raise AssertionError(f"{name}: mismatch\n--- expected ---\n{expected}\n--- actual ---\n{output}")


def main():
    if not CLI.is_file():
        raise SystemExit(f"CLI not found: {CLI} (run 'make config-ui' first)")

    # 1. Values override commented template defaults; unrelated template lines stay.
    expect(
        "basic",
        "mode = fallback\nsubtitle = \"Single Player\"\nfallback_delay = 10\n",
        TEMPLATE.replace("# mode = auto", "mode = fallback")
        .replace("subtitle = Steam via NotProton", "subtitle = Single Player")
        .replace("# fallback_delay = 3", "fallback_delay = 10"),
    )

    # 2. Empty values render as "key =".
    expect(
        "empty value",
        "subtitle =\nsmall_image =\n",
        TEMPLATE.replace("subtitle = Steam via NotProton", "subtitle ="),
    )

    # 3. Last duplicate wins.
    expect(
        "duplicate keys",
        "mode = auto\nmode = native_only\n",
        TEMPLATE.replace("# mode = auto", "mode = native_only"),
    )

    # 4. Quoted values are unquoted.
    expect(
        "quotes",
        "subtitle = 'Co-op Night'\n",
        TEMPLATE.replace("subtitle = Steam via NotProton", "subtitle = Co-op Night"),
    )

    # 5. Unknown keys are dropped (existing install.sh behavior).
    expect("unknown keys", "bogus = 1\n", TEMPLATE)

    # 6. CRLF input is tolerated.
    expect("crlf", "mode = fallback\r\n", TEMPLATE.replace("# mode = auto", "mode = fallback"))

    # 7. Invalid UTF-8 is replaced, not fatal.
    expect(
        "invalid utf8",
        b"mode = fallback\xff\n",
        TEMPLATE.replace("# mode = auto", "mode = fallback\ufffd"),
    )

    # 8. Every occurrence of a key is replaced.
    template_dupe = "# mode = auto\nmode = fallback\n"
    result, output = run_cli("mode = native_only\n", template_dupe)
    if result.returncode != 0 or output != "mode = native_only\nmode = native_only\n":
        raise AssertionError(f"duplicate template keys failed: {output!r} ({result.stderr.decode()})")

    # 9. A template without a trailing newline still gets one for replaced keys.
    result, output = run_cli("mode = fallback\n", "mode = auto")
    if result.returncode != 0 or output != "mode = fallback\n":
        raise AssertionError(f"no trailing newline failed: {output!r}")

    # 10. Failure leaves the destination untouched.
    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)
        output = tmpdir / "out.conf"
        output.write_text("keep me\n")
        result = subprocess.run(
            [str(CLI), "--port-config", str(tmpdir / "missing.conf"), str(tmpdir / "missing.conf"), str(output)],
            capture_output=True,
        )
        if result.returncode == 0:
            raise AssertionError("missing input should fail")
        if output.read_text() != "keep me\n":
            raise AssertionError("failure must not touch the destination")

    print("config porting tests passed")


if __name__ == "__main__":
    main()
