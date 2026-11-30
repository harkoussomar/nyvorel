#!/usr/bin/env python3
"""Isolated native runtime route check; no host service or display is changed."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

CRATE = Path(__file__).resolve().parents[1]
BINARY = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else CRATE / "target/release/nyvorel-arch-remote"
CLI = CRATE / "arch-remote"
PUBLIC_CLI = CRATE.parents[1] / "bin/nyvorel"


def call(executable, env, *args, timeout=30):
    output = subprocess.run([str(executable), *args], env=env, text=True,
                            capture_output=True, check=True, timeout=timeout)
    return json.loads(output.stdout)


def main():
    with tempfile.TemporaryDirectory(prefix="arch-remote-native-") as temporary:
        root = Path(temporary)
        home = root / "home"
        home.mkdir()
        runtime = root / "runtime"
        runtime.mkdir()
        shell = home / ".config/quickshell/nyvorel"
        scripts = shell / "scripts"
        (scripts / "system").mkdir(parents=True)
        (scripts / "arch-remote").mkdir()
        binary = scripts / "system/nyvorel-arch-remote"
        shutil.copy2(BINARY, binary)
        launcher = scripts / "arch-remote/nyvorel-arch-remote"
        launcher.write_text('#!/bin/sh\nexec "$(dirname "$0")/../system/nyvorel-arch-remote" "$@"\n')
        launcher.chmod(0o755)
        legacy_marker = root / "python-was-called"
        (scripts / "arch-remote/control_center.py").write_text(
            f"from pathlib import Path\nPath({str(legacy_marker)!r}).touch()\nraise SystemExit(99)\n")
        fakebin = root / "bin"
        fakebin.mkdir()
        for helper in ("ip", "hyprctl", "loginctl", "ethtool", "iw", "journalctl"):
            (fakebin / helper).symlink_to("/usr/bin/false")
        tailscale = fakebin / "tailscale"
        tailscale.write_text(
            "#!/bin/sh\n"
            'case "$*" in\n'
            '  "status --json") test -n "$FAKE_TAILSCALE_STATUS" && cat "$FAKE_TAILSCALE_STATUS" ;;\n'
            '  "serve status --json") printf "%s\\n" "${FAKE_SERVE_CONFIG:-null}" ;;\n'
            "  *) exit 1 ;;\n"
            "esac\n")
        tailscale.chmod(0o755)
        pkexec = fakebin / "pkexec"
        pkexec.write_text('#!/bin/sh\nexec "$@"\n')
        pkexec.chmod(0o755)
        ss = fakebin / "ss"
        ss.write_text(
            "#!/bin/sh\n"
            'case "${FAKE_LISTENERS:-unavailable}" in\n'
            "  empty) exit 0 ;;\n"
            "  present) printf 'LISTEN 0 32 127.0.0.1:8000 0.0.0.0:*\\n' ;;\n"
            '  unsafe) if [ -f "$FAKE_SHARE_ACTIVE" ]; then printf "LISTEN 0 32 0.0.0.0:8000 0.0.0.0:*\\n"; fi ;;\n'
            "  *) exit 1 ;;\n"
            "esac\n")
        ss.chmod(0o755)
        systemctl_calls = root / "systemctl-calls"
        systemctl = fakebin / "systemctl"
        systemctl.write_text(
            "#!/bin/sh\n"
            "printf '%s\\n' \"$*\" >> \"$FAKE_SYSTEMCTL_CALLS\"\n"
            'if [ -n "${FAKE_SNAPSHOT_GATE:-}" ] && [ "$1" = "show" ] && [ "$2" = "sshd" ]; then\n'
            "  touch \"$FAKE_SNAPSHOT_GATE.waiting\"\n"
            "  attempts=0\n"
            '  while [ ! -f "$FAKE_SNAPSHOT_GATE" ] && [ "$attempts" -lt 60 ]; do\n'
            "    sleep .05\n"
            "    attempts=$((attempts + 1))\n"
            "  done\n"
            "fi\n"
            'if [ -n "${FAKE_SHARE_ACTIVE:-}" ]; then\n'
            '  case "$*" in\n'
            '    "--user start lan-share") touch "$FAKE_SHARE_ACTIVE"; exit 0 ;;\n'
            '    "--user stop lan-share") rm -f "$FAKE_SHARE_ACTIVE"; exit 0 ;;\n'
            '    "--user show lan-share "*) if [ -f "$FAKE_SHARE_ACTIVE" ]; then\n'
            '      printf "LoadState=loaded\\nActiveState=active\\n"; exit 0\n'
            '    fi ;;\n'
            "  esac\n"
            "fi\n"
            'if [ "$*" = "start tailscaled" ] && [ -n "${FAKE_TAILSCALE_ACTIVE:-}" ]; then\n'
            '  touch "$FAKE_TAILSCALE_ACTIVE"; exit 0\n'
            "fi\n"
            'if [ "$1" = "show" ] && [ "$2" = "tailscaled" ] && [ -f "${FAKE_TAILSCALE_ACTIVE:-}" ]; then\n'
            '  printf "LoadState=loaded\\nActiveState=active\\n"; exit 0\n'
            "fi\n"
            "case \"$*\" in *show*) printf 'LoadState=loaded\\nActiveState=inactive\\n' ;; esac\n")
        systemctl.chmod(0o755)
        env = {**os.environ, "HOME": str(home), "USER": "isolated",
               "XDG_RUNTIME_DIR": str(runtime), "NYVOREL_ROOT": str(shell),
               "XDG_CONFIG_HOME": str(home / ".config"), "NYVOREL_PACKAGE_MODE": "0",
               "PATH": f"{fakebin}:/usr/bin:/bin", "FAKE_SYSTEMCTL_CALLS": str(systemctl_calls)}
        for key in ("DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS"):
            env.pop(key, None)

        assert call(launcher, env, "contract")["ok"] is True
        assert call(launcher, env, "selftest")["ok"] is True
        state = call(launcher, env, "snapshot", timeout=35)
        assert state["schema_version"] == 2 and len(state["security_checks"]) >= 15
        assert state["exposure"]["listener_evidence"]["available"] is False
        exposure_check = next(check for check in state["security_checks"] if check["id"] == "application-exposure")
        assert exposure_check["status"] == "unknown"
        assert call(launcher, env, "snapshot-cache")["generation"] == state["generation"]
        persisted = home / ".local/state/nyvorel/arch-remote/runtime-state.json"
        persisted.write_text(json.dumps({**state, "generated_at": time.time() - 600}))
        assert call(launcher, env, "snapshot-cache")["state"] == "cache-expired"
        gate = root / "snapshot-gate"
        older_env = {**env, "FAKE_SNAPSHOT_GATE": str(gate)}
        with subprocess.Popen([str(launcher), "snapshot"], env=older_env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as older:
            for _ in range(60):
                if gate.with_suffix(".waiting").is_file():
                    break
                time.sleep(.025)
            assert gate.with_suffix(".waiting").is_file()
            try:
                newer = call(launcher, env, "snapshot")
            finally:
                gate.touch()
            prior_output, errors = older.communicate(timeout=20)
            assert older.returncode == 0 and not errors, errors
            assert json.loads(prior_output)["generation"] < newer["generation"]
            assert call(launcher, env, "snapshot-cache")["generation"] == newer["generation"]
        assert call(launcher, env, "reference", timeout=35)["ok"] is True
        assert call(launcher, env, "pairing-capability", timeout=35)["ok"] is True
        assert call(launcher, env, "operation-start", "service", "unknown", "start")["error"] is True
        # A synthetic action may fail readiness, but it must complete in the Rust worker.
        started = call(launcher, {**env, "FAKE_SERVE_CONFIG": "{}"}, "operation-start", "service", "lan-share", "start")
        assert started["ok"] is True
        finished = call(launcher, env, "operation-wait", started["operation"]["id"], "20")
        assert finished["operation"]["active"] is False, finished
        assert systemctl_calls.is_file() and "--user start lan-share" in systemctl_calls.read_text()
        before = systemctl_calls.read_text().count("--user start lan-share")
        mixed = {"AllowFunnel": {"host.example.ts.net:443": True}}
        started = call(launcher, {**env, "FAKE_SERVE_CONFIG": json.dumps(mixed)},
                       "operation-start", "service", "lan-share", "start")
        finished = call(launcher, env, "operation-wait", started["operation"]["id"], "20")
        assert finished["operation"]["result_state"] == "share-exposure-unverified", finished
        assert systemctl_calls.read_text().count("--user start lan-share") == before
        active_marker = root / "unsafe-share-active"
        unsafe_env = {**env, "FAKE_SERVE_CONFIG": "{}", "FAKE_LISTENERS": "unsafe",
                      "FAKE_SHARE_ACTIVE": str(active_marker)}
        started = call(launcher, unsafe_env, "operation-start", "service", "lan-share", "start")
        assert started["ok"] is True, started
        finished = call(launcher, unsafe_env, "operation-wait", started["operation"]["id"], "20")
        assert finished["operation"]["result_state"] == "unsafe-sharing-stopped", finished
        assert not active_marker.exists()
        for evidence, expected in (
            ("unavailable", "stop-unverified"),
            ("present", "stopped-listener-present"),
            ("empty", "stopped"),
        ):
            stop_env = {**env, "FAKE_LISTENERS": evidence}
            started = call(launcher, stop_env, "operation-start", "service", "lan-share", "stop")
            assert started["ok"] is True, started
            finished = call(launcher, stop_env, "operation-wait", started["operation"]["id"], "20")
            assert finished["operation"]["result_state"] == expected, finished

        peer_fixture = root / "tailnet.json"
        peer_fixture.write_text(json.dumps({"BackendState": "NeedsLogin"}))
        network_env = {**env, "FAKE_TAILSCALE_STATUS": str(peer_fixture),
                       "FAKE_TAILSCALE_ACTIVE": str(root / "tailscale-active")}
        started = call(launcher, network_env, "operation-start", "system-service", "tailscaled", "start")
        finished = call(launcher, network_env, "operation-wait", started["operation"]["id"], "20")
        assert finished["operation"]["result_state"] == "sign-in-required", finished
        assert call(launcher, network_env, "snapshot")["setup"]["next_step"] == "connect-tailscale"
        tailnet = {
            "BackendState": "Running", "Self": {"ID": "desktop", "TailscaleIPs": ["100.64.0.2"]},
            "Peer": {
                "key1": {"ID": "mobile-1", "OS": "android", "HostName": "Pixel", "TailscaleIPs": ["100.64.0.3"]},
                "key2": {"ID": "mobile-2", "OS": "iOS", "HostName": "iPhone", "TailscaleIPs": ["100.64.0.4"]},
            },
        }
        peer_fixture.write_text(json.dumps(tailnet))
        phone_env = {**env, "FAKE_TAILSCALE_STATUS": str(peer_fixture), "FAKE_SERVE_CONFIG": "{}"}
        selector = call(launcher, phone_env, "snapshot")["tailscale"]["phone_selection"]
        assert selector["status"] == "choose-device"
        assert call(launcher, phone_env, "select-phone", "invalid")["error"] is True
        assert call(launcher, phone_env, "select-phone", "mobile-2")["ok"] is True
        phone_state = call(launcher, phone_env, "snapshot")
        assert phone_state["tailscale"]["phone"]["hostname"] == "iPhone"
        assert phone_state["ssh"]["configuration_context"]["source"] == "100.64.0.4"
        assert call(launcher, phone_env, "confirm-phone-login", "mobile-1")["error"] is True
        assert call(launcher, phone_env, "confirm-phone-login", "mobile-2")["ok"] is True
        assert call(launcher, phone_env, "snapshot")["phone_guide"]["readiness"]["ssh"]["state"] == "user-confirmed"
        reference = call(launcher, phone_env, "reference")
        status_entry = next(item for section in reference["sections"] for item in section["entries"]
                            if item["id"] == "phone-status")
        assert status_entry["command"] == "ssh isolated@100.64.0.2 'nyvorel remote status'"
        del tailnet["Peer"]["key2"]
        peer_fixture.write_text(json.dumps(tailnet))
        assert call(launcher, phone_env, "snapshot")["tailscale"]["phone_selection"]["status"] == "saved-device-missing"
        assert call(launcher, phone_env, "select-phone", "")["ok"] is True
        pixel = call(launcher, phone_env, "snapshot")
        assert pixel["tailscale"]["phone"]["hostname"] == "Pixel"
        assert pixel["phone_guide"]["readiness"]["ssh"]["state"] != "user-confirmed"
        cli = root / "arch-remote"
        shutil.copy2(CLI, cli)
        cli.chmod(0o755)
        result = subprocess.run([str(cli), "status"], env=env, text=True,
                                capture_output=True, check=True, timeout=35)
        assert "ARCH REMOTE STATUS" in result.stdout
        for cli_env in (env, {**env, "NYVOREL_PACKAGE_MODE": "1", "NYVOREL_PACKAGE_SOURCE_ROOT": str(shell.parent)}):
            package_mode = cli_env.get("NYVOREL_PACKAGE_MODE") == "1"
            if package_mode:
                (shell.parent / "quickshell").symlink_to(shell)
            result = subprocess.run(["bash", str(PUBLIC_CLI), "remote", "status"], env=cli_env, text=True,
                                    capture_output=True, check=True, timeout=35)
            assert "ARCH REMOTE STATUS" in result.stdout
        assert not legacy_marker.exists(), "Legacy Python controller was launched"
    print("Full native Arch Remote: launcher, freshness, phone selection, exposure, operations, pairing, and CLI passed")


if __name__ == "__main__":
    main()
