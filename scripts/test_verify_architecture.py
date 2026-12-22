import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import verify


class VerificationArchitectureTests(unittest.TestCase):
    def test_client_selects_hardware_architecture_before_spawning_host(self):
        # An Intel Python/terminal must not make an Apple Silicon GUI test use Rosetta.
        for arm_support, expected in [("1\n", "arm64"), ("0\n", "x86_64"), ("", "x86_64")]:
            with self.subTest(arm_support=arm_support), tempfile.TemporaryDirectory() as folder:
                process = SimpleNamespace(stdout=io.StringIO('{"action":"host.ready"}\n'), poll=lambda: 0)
                hardware = subprocess.CompletedProcess([], 0, stdout=arm_support)
                with patch.object(verify, "bundle_executable", return_value=Path(folder) / "zbox-host"), \
                     patch.object(verify.subprocess, "run", return_value=hardware), \
                     patch.object(verify.subprocess, "Popen", return_value=process) as spawn:
                    client = verify.Client(Path(folder), Path(folder) / "stderr.log")
                    client.close()
                self.assertEqual(spawn.call_args.args[0], ["/usr/bin/arch", "-" + expected,
                                 str(Path(folder) / "zbox-host"), "--background",
                                 "-ApplePersistenceIgnoreState", "YES"])
                self.assertEqual(spawn.call_args.kwargs["env"]["TOOLBOX_DATA_ROOT"], folder)


if __name__ == "__main__":
    unittest.main()
