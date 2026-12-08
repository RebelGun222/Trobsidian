"""Run with python test-package-windows-preview.py and PowerShell 7 on PATH.

This tests the packaging decision with synthetic evidence, not the Windows UI.
"""

import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile


PROJECT = """
PhpDirtyBefore Bound NoteA NoteB BomCrLf InvalidEncoding PhpExactAfter
DiskUnchanged StockProfileUnchanged WideSidebar NarrowNavigator
NativeFolderPicker CancelKeepsNote SwitchesIndependentFolder SeparateBytesUnchanged
""".split()
NO_PROJECT = """
InstallFromZip NoProject EmptyFolderRow ReaderHistory ReadBoundary
SeparateBytesUnchanged StockProfileUnchanged
""".split()


def digest(data):
    return hashlib.sha256(data).hexdigest().upper()


def check(label, switches, *, version="0.9.0-dev.8", change_gate=None,
          gate_value=None, wrong_hash=None, success=False, expected_error=None):
    with tempfile.TemporaryDirectory(prefix="trobsidian-package-test-") as directory:
        root = Path(directory)
        exe = b"fixture-exe-for-packaging"
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, "w") as nested:
            nested.writestr("plugin.json", json.dumps({"id": "trobsidian", "version": version}))
            nested.writestr("plugin.wasm", b"fixture-wasm-for-packaging")
        plugin = archive.getvalue()
        name = f"Trobsidian for windows {version}.zip"

        def write(path, data):
            file = root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))

        for path, data in {
            "plugin.json": json.dumps({"version": version}),
            "host/target/debug/trorpad.exe": exe,
            ".baseline/" + name: plugin,
            "docs/windows-preview.ru.md": "Test installation instructions",
            "host/LICENSE-MIT": "MIT fixture",
            "host/LICENSE-APACHE": "Apache fixture",
        }.items():
            write(path, data)

        for evidence, required in (
            (".vault-evidence", PROJECT), (".reader-history-evidence", NO_PROJECT),
            (".vault-no-project-evidence", NO_PROJECT), (".tree-evidence", PROJECT),
        ):
            flags = dict.fromkeys(required, True)
            host_hash, plugin_hash = digest(exe), digest(plugin)
            if evidence == ".reader-history-evidence":
                if change_gate and gate_value is None:
                    flags.pop(change_gate)
                elif change_gate:
                    flags[change_gate] = gate_value
                if wrong_hash == "host":
                    host_hash = "WRONG"
                if wrong_hash == "plugin":
                    plugin_hash = "WRONG"
            write(evidence + "/desktop-checks.json", json.dumps(flags))
            write(evidence + "/host-sha256.txt", host_hash)
            write(evidence + "/plugin-sha256.txt", plugin_hash)

        env = dict(os.environ, GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted",
                   RUNNER_TEMP=directory, GITHUB_SHA="0" * 40, POWERSHELL_TELEMETRY_OPTOUT="1")
        for variable in ("XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "DOTNET_CLI_HOME"):
            location = root / variable.lower()
            location.mkdir()
            env[variable] = str(location)
        result = subprocess.run(
            [SHELL, "-NoProfile", "-File", SCRIPT, *switches],
            cwd=root, env=env, capture_output=True, text=True, timeout=30,
        )
        output = root / "dist" / name
        if success:
            assert result.returncode == 0, (label, result.stdout, result.stderr)
            with zipfile.ZipFile(output) as packaged:
                assert packaged.read("Trobsidian for windows.exe") == exe
                assert packaged.read("Trobsidian plugin.zip") == plugin
        else:
            assert result.returncode != 0 and not output.exists(), (
                label, result.returncode, result.stdout, result.stderr, output.exists()
            )
            assert expected_error in result.stderr, (label, result.stderr)
        print(f"{label}: passed", flush=True)


if __name__ == "__main__":
    SHELL = os.environ.get("PWSH") or shutil.which("pwsh")
    if not SHELL:
        sys.exit("Install PowerShell 7 or set PWSH to its executable.")
    SCRIPT = Path(__file__).with_name("package-windows-preview.ps1").resolve()
    native = ["-NativeVault"]
    readers = [*native, "-ReaderHistory"]
    check("cannot-use-legacy-gate", [], expected_error="reader history acceptance gate")
    check("cannot-use-native-only", native, expected_error="reader history acceptance gate")
    for gate, value, label in (
        ("InstallFromZip", None, "missing-install"), ("InstallFromZip", False, "failed-install"),
        ("InstallFromZip", "true", "string-is-not-proof"), ("ReadBoundary", None, "missing-limit"),
        ("ReaderHistory", False, "failed-history"),
    ):
        check(label, readers, change_gate=gate, gate_value=value, expected_error=gate)
    for wrong in ("host", "plugin"):
        check(f"changed-{wrong}", readers, wrong_hash=wrong, expected_error="differs from")
    check("all-gates", readers, success=True)
    check("dev7-remains-valid", native, version="0.9.0-dev.7", success=True)
