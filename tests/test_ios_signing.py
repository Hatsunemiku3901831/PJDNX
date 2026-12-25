import os
import plistlib
import unittest
from datetime import datetime
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import ios


MEMORY = "com.apple.developer.kernel.increased-memory-limit"


class IOSSigningTests(unittest.TestCase):
    def test_environment_disables_entitlements(self):
        work = Path(self.enterContext(TemporaryDirectory()))
        with patch.object(ios, "GRAPHICS", work), patch.dict(os.environ, DM_ENTITLEMENTS="caller.entitlements"):
            env = ios.environment(work, work / "arm", "example.app", "TEAM")
        self.assertEqual(env["DM_ENTITLEMENTS"], "")
        self.assertEqual(env["AOC"], "")
        self.assertEqual(env["DM_COPY_ROMFS"], "NO")

    def setUp(self):
        self.allowed = {"application-identifier": "TEAM.example.app", "get-task-allow": True}
        self.signed = {**self.allowed, "com.apple.developer.team-identifier": "TEAM"}

    def provision(self):
        profile = dict(ProvisionedDevices=["device"], ExpirationDate=datetime(2099, 1, 1),
                       TeamIdentifier=["TEAM"], Entitlements=self.allowed)
        outputs = [plistlib.dumps(profile), plistlib.dumps(self.signed)]
        with patch.object(ios.subprocess, "check_output", side_effect=outputs):
            return ios.provisioning(Path("Example.app"), "example.app", "device")

    def test_default_memory_limit_with_current_and_legacy_profiles(self):
        self.assertIs(self.provision()["increasedMemory"], False)
        self.allowed[MEMORY] = True
        self.assertIs(self.provision()["increasedMemory"], False)

    def test_rejects_memory_entitlement_in_signature(self):
        self.allowed[MEMORY] = True
        for value in (True, False):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "increased-memory-limit"):
                self.signed[MEMORY] = value
                self.provision()

    def test_requires_get_task_allow_in_both(self):
        for source, entitlements in (("signature", self.signed), ("profile", self.allowed)):
            with self.subTest(source=source), patch.dict(entitlements):
                del entitlements["get-task-allow"]
                with self.assertRaisesRegex(ValueError, "get-task-allow"):
                    self.provision()
