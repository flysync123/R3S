"""Exercise ImmortalWrt Source route scripts without building firmware."""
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
GIT = shutil.which("git")
if os.name == "nt":
    BASH = r"C:\Program Files\Git\usr\bin\bash.exe"
REVISION = "0123456789abcdef0123456789abcdef01234567"


def shell_path(path):
    value = Path(path).resolve().as_posix()
    return "/" + value[0].lower() + value[2:] if os.name == "nt" else value


@unittest.skipUnless(BASH and Path(BASH).is_file() and GIT, "Bash and Git are required")
class SourceRouteTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="r3s-source-test-")
        self.addCleanup(self.scratch.cleanup)
        self.tree = Path(self.scratch.name)
        self.bin = self.tree / "bin"
        self.bin.mkdir()
        self.build = self.tree / "openwrt"
        self.output = self.build / "bin/targets/rockchip/armv8"
        self.output.mkdir(parents=True)
        self.release = self.tree / "release_files"
        self.dep_revision = ""
        for line in (ROOT / "immortalwrt-source/dependencies.conf").read_text(encoding="utf-8").splitlines():
            if line.startswith("package|luci-theme-maofan|"):
                self.dep_revision = line.split("|")[3]
        self.env = dict(
            os.environ,
            GITHUB_WORKSPACE=shell_path(self.tree),
            GITHUB_ENV=shell_path(self.tree / "github.env"),
            GITHUB_RUN_ID="123456789",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_REPOSITORY="example/fixture",
            GITHUB_SHA=REVISION,
            BUILD_DIR=shell_path(self.build),
            REPO_BRANCH="v25.12.3",
            TARGET="rockchip",
            SUBTARGET="armv8",
            PROFILE="friendlyarm_nanopi-r3s",
            ROOTFS_PARTSIZE="4096",
        )

    def write(self, relative, content):
        target = self.tree / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
        target.chmod(0o755)
        return target

    def run_script(self, name, *args, cwd=None, **extra_env):
        env = dict(self.env, **extra_env)
        return subprocess.run(
            [BASH, "--noprofile", "--norc", "-c",
             'export PATH="$1:/usr/bin:/bin:$PATH"; shift; exec bash "$@"',
             "test-source", shell_path(self.bin), shell_path(ROOT / "immortalwrt-source" / name), *args],
            cwd=cwd or self.tree, env=env, capture_output=True, text=True, encoding="utf-8", timeout=20,
        )

    def test_route_is_completely_isolated(self):
        for path in list((ROOT / "immortalwrt-source").glob("*.sh")) + [ROOT / "immortalwrt-source/dependencies.conf"]:
            text = path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r'(?<![A-Za-z0-9_.-])(?:immortalwrt-imagebuilder|openwrt-custom|imagebuilder|customer)/|scripts/(?:build|customer)/')
        workflow = (ROOT / ".github/workflows/build-immortalwrt-source.yml").read_text(encoding="utf-8")
        self.assertLess(workflow.index("03-prepare-packages.sh"), workflow.index("./scripts/feeds install -a"))

    def test_resolve_ref_accepts_tag_and_normalizes_bare_version(self):
        self.write("bin/git", '''#!/bin/bash
if [ "$1" = check-ref-format ]; then exec /usr/bin/git "$@"; fi
if [ "$1" = ls-remote ]; then
    ref=${@: -1}
    if [ "$ref" = "refs/tags/v25.12.3" ]; then exit 0; fi
    exit 2
fi
exit 90
''')
        res = self.run_script("01-resolve-ref.sh", "https://example.invalid/immortalwrt.git", "25.12.3")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(res.stdout.strip(), "v25.12.3")

    def test_prepare_packages_installs_maofan_feeds_and_source_files(self):
        self.write("openwrt/feeds.conf.default", "src-git packages https://example.test/packages\nsrc-git nikki https://old.test\n")
        for pkg in ("luci-theme-maofan", "luci-app-maofan", "maofan-data", "maofan-stun"):
            self.write(f"fixtures/luci-theme-maofan/packages/{pkg}/Makefile", f"PKG_NAME:={pkg}\n")
        self.write("fixtures/luci-theme-maofan/packages/maofan-data/root/etc/init.d/maofan-collector", "#!/bin/sh\n")
        self.write("fixtures/luci-theme-maofan/README.md", "# outside openwrt package\n")
        self.write("immortalwrt-source/files/etc/uci-defaults/99-r3s-optimize", "#!/bin/sh\n")
        self.write("bin/git", f'''#!/bin/bash
set -eu
if [ "$1" = clone ]; then
    mkdir -p "${{@: -1}}"
    exit 0
fi
[ "$1" = -C ] || exit 90
path=$2
shift 2
if [ "$1" = -c ]; then shift 2; fi
case "$1" in
    fetch) printf '%s\\n' "${{@: -1}}" > "$path/.test-revision" ;;
    checkout) cp -a ../fixtures/luci-theme-maofan/. "$path/" ;;
    rev-parse) printf '%s\\n' "{self.dep_revision}" ;;
    *) exit 91 ;;
esac
''')
        res = self.run_script("03-prepare-packages.sh", cwd=self.build)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        feeds = (self.build / "feeds.conf.default").read_text(encoding="utf-8")
        self.assertIn("src-git nikki https://github.com/nikkinikki-org/OpenWrt-nikki.git^", feeds)
        self.assertIn("src-git vantage https://github.com/anothadev/luci-theme-vantage.git^", feeds)
        for pkg in ("luci-theme-maofan", "luci-app-maofan", "maofan-data", "maofan-stun"):
            installed = self.build / "package/custom" / pkg
            self.assertTrue((installed / "Makefile").is_file())
            self.assertFalse((installed / "README.md").exists())
        self.assertTrue(os.access(self.build / "package/custom/maofan-data/root/etc/init.d/maofan-collector", os.X_OK))
        self.assertTrue((self.build / "files/etc/uci-defaults/99-r3s-optimize").is_file())

    def test_generate_config_selects_nikki_maofan_vantage_and_checks_dropped_options(self):
        self.write("bin/make", "#!/bin/bash\nexit 0\n")
        res = self.run_script("04-generate-config.sh", cwd=self.build)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        config = (self.build / ".config").read_text(encoding="utf-8")
        for expected in (
            "CONFIG_PACKAGE_nikki=y\n",
            "CONFIG_PACKAGE_luci-app-nikki=y\n",
            "CONFIG_PACKAGE_mihomo-meta=y\n",
            "CONFIG_PACKAGE_luci-theme-maofan=y\n",
            "CONFIG_PACKAGE_luci-app-maofan=y\n",
            "CONFIG_PACKAGE_luci-theme-vantage=y\n",
            "CONFIG_PACKAGE_luci-app-librespeed=y\n",
            "CONFIG_PACKAGE_librespeed-cli=y\n",
            "CONFIG_PACKAGE_librespeed-go=y\n",
        ):
            self.assertIn(expected, config)
        for removed in ("argon", "7dollar", "homeproxy", "sing-box", "localclash"):
            self.assertNotIn(removed, config)

        self.write("bin/make", "#!/bin/bash\nsed -i '/^CONFIG_PACKAGE_luci-app-nikki=y$/d' .config\n")
        bad = self.run_script("04-generate-config.sh", cwd=self.build)
        self.assertNotEqual(bad.returncode, 0)
        self.assertIn("luci-app-nikki", bad.stderr)

        self.write("bin/make", "#!/bin/bash\nsed -i 's/^CONFIG_PACKAGE_dnsmasq=n$/CONFIG_PACKAGE_dnsmasq=y/' .config\n")
        dnsmasq_conflict = self.run_script("04-generate-config.sh", cwd=self.build)
        self.assertNotEqual(dnsmasq_conflict.returncode, 0)
        self.assertIn("dnsmasq", dnsmasq_conflict.stderr)

    def test_compile_retries_serially_and_preserves_exit_code(self):
        self.write("openwrt/.config", "CONFIG_TARGET_rockchip=y\n")
        self.write("bin/make", '''#!/bin/bash
printf '%s\\n' "$*" >> make-calls.log
if [ "$1" = -j4 ]; then exit "${PARALLEL_STATUS:-0}"; fi
exit "${SERIAL_STATUS:-0}"
''')
        ok_res = self.run_script("05-build-firmware.sh", cwd=self.build, BUILD_JOBS="4")
        self.assertEqual(ok_res.returncode, 0)
        self.assertEqual((self.build / "make-calls.log").read_text().splitlines(), ["-j4"])

        (self.build / "make-calls.log").unlink()
        fail_res = self.run_script("05-build-firmware.sh", cwd=self.build, BUILD_JOBS="4", PARALLEL_STATUS="2", SERIAL_STATUS="42")
        self.assertEqual(fail_res.returncode, 42)
        self.assertEqual((self.build / "make-calls.log").read_text().splitlines(), ["-j4", "-j1 V=s"])

    def test_collect_release_records_source_revisions_and_checksums(self):
        self.write("bin/git", f'''#!/bin/bash
case "$3" in
    rev-parse) printf '%s\\n' '{REVISION}' ;;
    remote) printf '%s\\n' 'https://example.invalid/fixture.git' ;;
    *) exit 90 ;;
esac
''')
        self.write("openwrt/.config", "CONFIG_PACKAGE_luci=y\n")
        self.write("openwrt/.config.requested", "CONFIG_PACKAGE_luci=y\n")
        for name in ("config.buildinfo", "feeds.buildinfo", "version.buildinfo"):
            self.write("openwrt/bin/targets/rockchip/armv8/" + name, "fixture metadata\n")
        self.write("openwrt/bin/targets/rockchip/armv8/profiles.json", "{}\n")
        self.write("openwrt/bin/targets/rockchip/armv8/immortalwrt-rockchip-armv8.manifest", "luci - fixture\n")
        for filesystem in ("squashfs", "ext4"):
            (self.output / f"immortalwrt-friendlyarm_nanopi-r3s-{filesystem}-sysupgrade.img.gz").write_bytes(b"fixture")
        for relative in ("feeds/packages", "package/custom/luci-app-localclash", "pinned-sources/localclash-luci"):
            (self.build / relative / ".git").mkdir(parents=True)

        res = self.run_script("06-collect-release.sh")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        revisions = (self.release / "source-revisions.tsv").read_text()
        self.assertIn(f"pinned-sources/localclash-luci\t{REVISION}\t", revisions)
        self.assertIn("route=ImmortalWrt-Source\n", (self.release / "build-info.txt").read_text())
        self.assertIn(f"ImmortalWrt-R3S-Source-v25.12.3-{REVISION[:12]}-123456789.1", (self.tree / "github.env").read_text())
        checked = set()
        for entry in (self.release / "sha256sums.txt").read_text().splitlines():
            digest, filename = entry[:64], entry[66:]
            self.assertEqual(hashlib.sha256((self.release / filename).read_bytes()).hexdigest(), digest)
            checked.add(filename)
        self.assertEqual(checked, {path.name for path in self.release.iterdir()} - {"sha256sums.txt"})


if __name__ == "__main__":
    unittest.main()
