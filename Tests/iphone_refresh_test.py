"""Run on macOS with python3 Tests/iphone_refresh_test.py. No device required."""

from datetime import datetime, timedelta, timezone
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest


TEAM = "TESTTEAM42"
DEVICE = "00000000-0000000000000000"
BUNDLE = "local.vihlyanec.finances.dev"
SOURCE = Path(__file__).resolve().parents[1] / "Scripts/refresh-iphone.sh"


def profile(expiry):
    return plistlib.dumps({
        "ExpirationDate": expiry.replace(tzinfo=None), "TeamIdentifier": [TEAM],
        "ProvisionedDevices": [DEVICE], "Entitlements": {"application-identifier": f"{TEAM}.{BUNDLE}"},
    })


@unittest.skipUnless(sys.platform == "darwin", "Uses macOS lockf, date and plutil")
class RefreshTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = Path(tempfile.mkdtemp(prefix="finances-iphone-tests-"))
        archive = root.parent / "Finances-Build-Archive"
        archive.mkdir(exist_ok=True)
        cls.addClassCleanup(shutil.move, str(root), str(archive))
        cls.root = root
        for folder in ("Scripts", "Sources", "Tests", "Resources/iOS", "bin"):
            (root / folder).mkdir(parents=True)
        (root / "Package.swift").touch()
        (root / "Resources/iOS/Info.plist").write_bytes(plistlib.dumps({}))
        project = root / "Finances.xcodeproj"
        schemes = project / "xcshareddata/xcschemes"
        schemes.mkdir(parents=True)
        (schemes / "FinancesiPhone.xcscheme").touch()
        (project / "project.pbxproj").write_bytes(plistlib.dumps({
            "rootObject": "root", "objects": {
                "root": {"targets": ["app"]},
                "app": {"name": "FinancesiPhone", "buildConfigurationList": "config"},
                "config": {"buildConfigurations": []},
            },
        }))
        script = SOURCE.read_text()
        for name, body in {
            "launchctl": "exit 64",
            "devicectl": "exit 64",
            "xcodebuild": """
                if [[ ! -d "$FAKE_CACHE" ]]; then
                    echo "error: No Accounts: Add a new account in Accounts settings."
                    exit 65
                fi
                cached="$FAKE_CACHE/current.mobileprovision"
                if [[ ! -e "$cached" ]]; then
                    test -f "$FAKE_CACHE/another.mobileprovision" || exit 65
                    echo cache-miss >> "$HOME/calls"
                    test -f "$HOME/new-profile" || exit 65
                    cp "$HOME/new-profile" "$cached" || exit 65
                fi
                cp "$cached" "$FAKE_EMBEDDED"
            """,
            "osascript": "exit 0",
            "security": 'cat "$4"',
            "codesign": f'printf "Identifier={BUNDLE}\\nTeamIdentifier={TEAM}\\n"',
            "xcrun": """case "$*" in
                "devicectl device info lockState "*) echo "{\\"result\\":{\\"unlockedSinceBoot\\":$READY}}" ;;
                "devicectl device install app "*) test "$READY" = true ;;
                *) exit 64 ;;
            esac""",
        }.items():
            stub = root / "bin" / name
            stub.write_text(f'#!/bin/bash\necho "{name} $*" >> "$HOME/calls"\n{body}\n')
            stub.chmod(0o700)
            prefix = "/bin" if name == "launchctl" else "/usr/bin"
            script = script.replace(f"{prefix}/{name}", f'"{stub}"')
        cls.script = root / "Scripts/refresh-iphone.sh"
        cls.script.write_text(script)

    def setUp(self):
        self.home = self.root / self._testMethodName
        self.state = self.home / "Library/Application Support/Finances/iPhoneRefresh/State"
        self.state.mkdir(parents=True)
        self.calls = self.home / "calls"
        self.calls.touch()
        self.expiry = self.state / "installed-expiry.txt"
        self.status = self.state / "last-status.txt"
        self.cache = self.home / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        app = self.state / "DerivedData/Build/Products/Debug-iphoneos/Финансы.app"
        self.embedded = app / "embedded.mobileprovision"
        self.later = datetime.now(timezone.utc) + timedelta(days=5)
        self.stamp = self.later.strftime("%Y-%m-%dT%H:%M:%SZ")

    def invoke(self, action="--refresh", ready=False, expected=0):
        args = [] if action == "--status" else [TEAM, DEVICE, str(self.state)]
        result = subprocess.run(
            ["/bin/bash", self.script, action, *args], cwd=self.home, timeout=15,
            env={"PATH": f"{self.root}/bin:/bin:/usr/bin", "HOME": str(self.home),
                 "FAKE_CACHE": str(self.cache), "FAKE_EMBEDDED": str(self.embedded),
                 "TMPDIR": str(self.home), "READY": str(ready).lower()},
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, expected, result.stderr)
        return result.stdout

    def test_valid_profile_needs_no_tools(self):
        self.expiry.write_text(self.stamp)
        self.invoke()
        self.assertEqual(self.calls.read_text(), "")

    def test_status_defaults_to_agent_state(self):
        self.status.write_text("agent status")
        self.assertIn("agent status", self.invoke("--status"))
        self.assertEqual(self.calls.read_text(), "")

    def test_no_installation_record_still_attempts_build(self):
        self.invoke(expected=1)
        self.assertIn("xcodebuild ", self.calls.read_text())
        self.assertFalse(self.expiry.exists())

    def test_account_error_persists_during_backoff(self):
        old = "2020-01-01T00:00:00Z"
        self.expiry.write_text(old)
        self.invoke(expected=1)
        status = self.status.read_text()
        self.assertIn("Apple Accounts", status)
        self.invoke()
        self.assertEqual(self.status.read_text(), status)
        calls = self.calls.read_text()
        self.assertEqual(calls.count("xcodebuild "), 1)
        self.assertEqual(calls.count("osascript "), 1)
        (self.state / "last-build-attempt.txt").write_text("1\n")
        self.invoke(expected=1)
        self.assertEqual(self.calls.read_text().count("xcodebuild "), 2)
        self.assertEqual(self.calls.read_text().count("osascript "), 1)
        self.assertEqual(self.expiry.read_text(), old)

    def test_waits_for_device_then_installs_cached_build(self):
        old = "2020-01-01T00:00:00Z"
        self.expiry.write_text(old)
        (self.state / "built-expiry.txt").write_text(self.stamp)
        self.embedded.parent.mkdir(parents=True)
        self.embedded.write_bytes(profile(self.later))
        self.invoke()
        self.assertEqual(self.expiry.read_text(), old)
        self.assertNotIn("device install", self.calls.read_text())
        self.invoke(ready=True)
        self.assertEqual(self.expiry.read_text().strip(), self.stamp)
        self.assertEqual(self.calls.read_text().count("device install app "), 1)
        self.assertNotIn("xcodebuild ", self.calls.read_text())

    def retry_with_cached_profile(self, success):
        tomorrow = datetime.now(timezone.utc) + timedelta(days=1)
        old_stamp = tomorrow.strftime("%Y-%m-%dT%H:%M:%SZ")
        old = profile(tomorrow)
        self.expiry.write_text(old_stamp)
        self.embedded.parent.mkdir(parents=True)
        self.cache.mkdir(parents=True)
        cached = self.cache / "current.mobileprovision"
        other = self.cache / "another.mobileprovision"  # Sorted before the exact match.
        cached.write_bytes(old)
        other.write_bytes(old + b"\n")  # Same metadata, different bytes.
        if success:
            (self.home / "new-profile").write_bytes(profile(self.later))
        self.invoke(ready=True, expected=0 if success else 1)
        calls = self.calls.read_text()
        self.assertEqual(calls.count("xcodebuild "), 2)
        self.assertEqual(calls.count("cache-miss"), 1)
        self.assertEqual(other.read_bytes(), old + b"\n")
        self.assertEqual(cached.read_bytes(), profile(self.later) if success else old)
        self.assertEqual(self.expiry.read_text().strip(), self.stamp if success else old_stamp)
        return calls

    def test_rechecks_and_installs_new_profile_without_overwriting_it(self):
        calls = self.retry_with_cached_profile(success=True)
        self.assertEqual(calls.count("security cms "), 2)
        self.assertEqual(calls.count("codesign --verify "), 2)
        self.assertEqual(calls.count("device install app "), 1)

    def test_restores_cached_profile_when_second_build_fails(self):
        calls = self.retry_with_cached_profile(success=False)
        self.assertNotIn("device install", calls)


if __name__ == "__main__":
    unittest.main()
