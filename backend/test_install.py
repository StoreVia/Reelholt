import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import install


class DemucsInstallTests(unittest.TestCase):
    def test_private_dependencies_and_audio_check(self):
        for arch in ("arm64", "x86_64"):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as tmp:
                stage = Path(tmp)
                (stage/"package").mkdir()
                with patch.object(install, "pip") as pip, patch.object(install, "verify_demucs",return_value="4.1.0") as verify:
                    self.assertEqual(install.install("demucs",stage,arch),"4.1.0")
                libs = stage/"package/lib"
                self.assertEqual(pip.call_args.args[:2], (libs,"demucs"))
                numpy = next(pkg for pkg in pip.call_args.args[2:] if pkg.startswith("numpy"))
                if arch == "x86_64":
                    self.assertIn("<2",numpy)
                verify.assert_called_once_with(libs,stage)

    def test_failed_audio_check_blocks_activation(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = Path(tmp)
            (stage/"package").mkdir()
            with patch.object(install, "pip"), patch.object(install, "verify_demucs",side_effect=ValueError("broken audio")):
                with self.assertRaisesRegex(ValueError, "broken audio"):
                    install.install("demucs",stage,"arm64")
            self.assertFalse((stage/"package/version").exists())
