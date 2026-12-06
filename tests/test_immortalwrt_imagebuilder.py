"""Exercise ImageBuilder release collection and route isolation."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")
if os.name == "nt":
    BASH = r"C:\Program Files\Git\usr\bin\bash.exe"
REVISION = "0123456789abcdef0123456789abcdef01234567"


def shell_path(path):
    value = Path(path).resolve().as_posix()
    return "/" + value[0].lower() + value[2:] if os.name == "nt" else value


@unittest.skipUnless(BASH and Path(BASH).is_file(), "Bash is required")
class ImmortalWrtImageBuilderRouteTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="r3s-ib-test-")
        self.addCleanup(self.scratch.cleanup)
        self.tree = Path(self.scratch.name)
        self.bin = self.tree / "bin"
        self.bin.mkdir()
        self.build = self.tree / "ib"
        self.output = self.build / "bin/targets/rockchip/armv8"
        self.output.mkdir(parents=True)
        self.release = self.tree / "release_files"
        self.write("bin/git", f'''#!/bin/bash
case "$3" in
    rev-parse) printf '%s\\n' '{REVISION}' ;;
    remote) printf '%s\\n' 'https://example.invalid/fixture.git' ;;
    *) exit 90 ;;
esac
''')
        self.write("ib/.config", "CONFIG_PACKAGE_luci=y\n")
        for name in ("config.buildinfo", "feeds.buildinfo", "version.buildinfo"):
            self.write("imagebuilder-buildinfo/" + name, "fixture metadata\n")
        self.write("imagebuilder-buildinfo/sha256sums", "fixture official metadata checksum\n")
        self.write("imagebuilder.sha256", "fixture archive checksum\n")
        self.write("ib/bin/targets/rockchip/armv8/profiles.json", "{}\n")
        self.write("ib/bin/targets/rockchip/armv8/immortalwrt-rockchip-armv8.manifest", "luci - fixture\nluci-app-nikki - 1.26.2-r1\n")
        for filesystem in ("squashfs", "ext4"):
            name = f"immortalwrt-25.12.2-friendlyarm_nanopi-r3s-{filesystem}-sysupgrade.img.gz"
            (self.output / name).write_bytes(b"fixture " + filesystem.encode())
        self.env = dict(
            os.environ,
            GITHUB_WORKSPACE=shell_path(self.tree),
            GITHUB_ENV=shell_path(self.tree / "github.env"),
            GITHUB_RUN_ID="123456789",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_REPOSITORY="example/fixture",
            GITHUB_SHA=REVISION,
            BUILD_DIR=shell_path(self.build),
            VERSION="25.12.2",
            TARGET="rockchip",
            SUBTARGET="armv8",
            PROFILE="friendlyarm_nanopi-r3s",
            ROOTFS_PARTSIZE="4096",
            IB_URL="https://example.invalid/imagebuilder.tar.zst",
            PACKAGES="luci nikki luci-app-nikki mihomo-meta luci-theme-vantage",
        )

    def write(self, relative, content):
        target = self.tree / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
        target.chmod(0o755)
        return target

    def run_script(self, name):
        return subprocess.run(
            [BASH, "--noprofile", "--norc", "-c",
             'export PATH="$1:/usr/bin:/bin:$PATH"; exec bash "$2"',
             "test-ib", shell_path(self.bin), shell_path(ROOT / "immortalwrt-imagebuilder" / name)],
            cwd=self.tree, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=20,
        )

    def test_route_is_completely_isolated(self):
        for path in (ROOT / "immortalwrt-imagebuilder").glob("*.sh"):
            text = path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r'(?<![A-Za-z0-9_.-])(?:immortalwrt-source|openwrt-custom|source|customer)/|scripts/(?:build|customer)/')

    def test_collect_release_outputs_baseline_and_checksums(self):
        result = self.run_script("03-collect-release.sh")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(list(self.release.glob("*.img.gz"))), 2)
        self.assertTrue((self.release / "imagebuilder.config").is_file())
        self.assertTrue((self.release / "imagebuilder-buildinfo.sha256").is_file())
        self.assertFalse((self.release / "final.config").exists())
        info = (self.release / "build-info.txt").read_text()
        self.assertIn("route=ImmortalWrt-ImageBuilder\n", info)
        self.assertIn("packages=luci nikki luci-app-nikki mihomo-meta luci-theme-vantage\n", info)
        self.assertIn("ImmortalWrt-R3S-ImageBuilder-25.12.2-123456789.1", (self.tree / "github.env").read_text())
        checked = set()
        for entry in (self.release / "sha256sums.txt").read_text().splitlines():
            digest, filename = entry[:64], entry[66:]
            self.assertEqual(hashlib.sha256((self.release / filename).read_bytes()).hexdigest(), digest)
            checked.add(filename)
        self.assertEqual(checked, {path.name for path in self.release.iterdir()} - {"sha256sums.txt"})

    def test_missing_firmware_or_nonempty_release_dir_fails(self):
        for path in self.output.glob("*.img.gz"):
            path.unlink()
        self.assertNotEqual(self.run_script("03-collect-release.sh").returncode, 0)

        self.write("release_files/keep.txt", "keep\n")
        self.assertNotEqual(self.run_script("03-collect-release.sh").returncode, 0)
        self.assertEqual((self.release / "keep.txt").read_text(), "keep\n")


if __name__ == "__main__":
    unittest.main()
