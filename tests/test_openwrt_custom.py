"""Exercise OpenWrt Custom route scripts without downloading packages or building firmware."""
import hashlib
import os
from pathlib import Path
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
class OpenWrtCustomRouteTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="openwrt-custom-test-")
        self.addCleanup(self.scratch.cleanup)
        self.tree = Path(self.scratch.name)
        self.bin = self.tree / "test-bin"
        self.bin.mkdir()
        self.dependencies = []
        for line in (ROOT / "openwrt-custom/dependencies.conf").read_text(encoding="utf-8").splitlines():
            if line.startswith(("feed|", "package|")):
                self.dependencies.append(line.split("|"))

    def write(self, relative, content):
        path = self.tree / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8", newline="\n")
        path.chmod(0o755)
        return path

    def run_script(self, script, *args, cwd=None, **extra):
        env = os.environ.copy()
        for key in ("TARGET", "SUBTARGET", "PROFILE", "ROOTFS_PARTSIZE", "GITHUB_WORKSPACE"):
            env.pop(key, None)
        env.update(extra)
        return subprocess.run(
            [BASH, "--noprofile", "--norc", "-c",
             'export PATH="$1:/usr/bin:/bin:$PATH"; shift; exec bash "$@"',
             "test-openwrt-custom", shell_path(self.bin), shell_path(ROOT / "openwrt-custom" / script), *args],
            cwd=cwd or self.tree, env=env, capture_output=True, text=True, encoding="utf-8", timeout=20,
        )

    def assert_success(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def prepare_packages(self):
        for kind, name, url, revision, relative in self.dependencies:
            if kind == "feed":
                self.write(relative + "/.test-revision", revision + "\n")
        localclash_fixture = "test-fixtures/localclash-luci/"
        self.write(localclash_fixture + "openwrt/luci-app-localclash/Makefile", "PKG_NAME:=luci-app-localclash\nPKG_VERSION:=0.100\n")
        self.write(localclash_fixture + "openwrt/luci-app-localclash/root/etc/config/localclash", "config subscription_schedule 'subscription_schedule'\n")
        self.write(localclash_fixture + "openwrt/luci-app-localclash/root/usr/libexec/rpcd/localclash", "#!/bin/sh\n")
        self.write(localclash_fixture + "scripts/unrelated.sh", "# repo helper outside openwrt package\n")
        self.write("scripts/feeds", '''#!/bin/bash
set -eu
printf '%s\\n' "$*" >> feeds-commands.log
[ "${TEST_FEEDS_STATUS:-0}" -eq 0 ] || exit "$TEST_FEEDS_STATUS"
''')
        self.write("package/base-files/files/etc/shadow", "root:*:0:0:99999:7:::\n")
        self.write("package/base-files/files/bin/config_generate", "192.168.1.1 OpenWrt 'UTC'\n")
        self.write("feeds/luci/collections/luci/Makefile", "+luci-light\n")
        self.write("feeds/luci/collections/luci-light/Makefile", "+luci-theme-bootstrap\n")
        self.write("test-bin/git", '''#!/bin/bash
set -eu
if [ "$1" = clone ]; then
    path=${@: -1}
    mkdir -p "$path"
    exit 0
fi
[ "$1" = -C ] || exit 90
path=$2
shift 2
if [ "$1" = -c ]; then shift 2; fi
case "$1" in
    fetch) printf '%s\\n' "${@: -1}" > "$path/.test-revision" ;;
    checkout)
        test -f "$path/.test-revision"
        if [ "$path" = pinned-sources/localclash-luci ]; then
            cp -a test-fixtures/localclash-luci/. "$path/"
        fi
        ;;
    rev-parse) cat "$path/.test-revision" ;;
    *) exit 91 ;;
esac
''')

    def test_route_is_completely_isolated_and_slimmed(self):
        for path in list((ROOT / "openwrt-custom").glob("*.sh")) + [ROOT / "openwrt-custom/dependencies.conf"]:
            text = path.read_text(encoding="utf-8")
            self.assertNotRegex(text, r'(?<![A-Za-z0-9_.-])(?:immortalwrt-imagebuilder|immortalwrt-source|imagebuilder|source)/|scripts/(?:build|customer)/')
        self.assertFalse(any(row[1] == "golang" for row in self.dependencies))
        self.assertNotIn("BUILD_MODE", (ROOT / "openwrt-custom/05-generate-config.sh").read_text(encoding="utf-8"))

    def test_resolve_ref_checks_tag_and_series_branch(self):
        self.write("test-bin/git", '''#!/bin/bash
if [ "$1" = check-ref-format ]; then exec /usr/bin/git "$@"; fi
if [ "$1" = ls-remote ]; then
    ref=${@: -1}
    if [ "$ref" = "refs/tags/v25.12.6" ]; then exit 0; fi
    exit 2
fi
exit 90
''')
        res = self.run_script("01-resolve-ref.sh", "https://example.invalid/openwrt.git", "25.12.6")
        self.assert_success(res)
        self.assertEqual(res.stdout.strip(), "v25.12.6")
        bad = self.run_script("01-resolve-ref.sh", "https://example.invalid/openwrt.git", "bad ref")
        self.assertNotEqual(bad.returncode, 0)

    def test_feeds_are_pinned_and_idempotent(self):
        self.write("feeds.conf.default", "# mosdns reference\nsrc-git packages https://example.test/packages\nsrc-git nikki https://old.test;main\n")
        self.assert_success(self.run_script("03-configure-feeds.sh"))
        once = (self.tree / "feeds.conf.default").read_text(encoding="utf-8")
        self.assert_success(self.run_script("03-configure-feeds.sh"))
        self.assertEqual(once, (self.tree / "feeds.conf.default").read_text(encoding="utf-8"))
        self.assertIn("# mosdns reference", once)
        self.assertIn("src-git packages https://example.test/packages", once)
        for kind, name, url, revision, path in self.dependencies:
            if kind == "feed":
                self.assertEqual(once.count(f"src-git {name} {url}^{revision}\n"), 1)
        self.assertNotIn("src-git nikki ", once)
        self.assertNotIn("src-git passwall ", once)

    def test_active_feeds_conf_takes_precedence_and_missing_fails(self):
        self.assertNotEqual(self.run_script("03-configure-feeds.sh").returncode, 0)
        self.write("feeds.conf", "src-git packages https://example.test/active\n")
        self.write("feeds.conf.default", "default unchanged\n")
        self.assert_success(self.run_script("03-configure-feeds.sh"))
        self.assertIn("^", (self.tree / "feeds.conf").read_text())
        self.assertEqual((self.tree / "feeds.conf.default").read_text(), "default unchanged\n")

    def test_prepare_packages_installs_plugins_sets_argon_and_preserves_base_files(self):
        self.prepare_packages()
        workspace = self.tree / "workspace"
        (workspace / "openwrt-custom/files/etc/uci-defaults").mkdir(parents=True)
        (workspace / "openwrt-custom/files/etc/uci-defaults/99-r3s-optimize").write_text("#!/bin/sh\n")
        before = {
            relative: (self.tree / relative).read_bytes()
            for relative in ("package/base-files/files/etc/shadow", "package/base-files/files/bin/config_generate")
        }
        for _ in range(2):
            self.assert_success(self.run_script("04-prepare-packages.sh", GITHUB_WORKSPACE=shell_path(workspace)))
            for relative, content in before.items():
                self.assertEqual((self.tree / relative).read_bytes(), content)
            installed = self.tree / "package/custom/luci-app-localclash"
            self.assertTrue((installed / "Makefile").is_file())
            self.assertTrue(os.access(installed / "root/usr/libexec/rpcd/localclash", os.X_OK))
            self.assertFalse((installed / "scripts/unrelated.sh").exists())
            self.assertTrue((self.tree / "files/etc/uci-defaults/99-r3s-optimize").is_file())
            self.assertIn("luci-theme-argon", (self.tree / "feeds/luci/collections/luci-light/Makefile").read_text())
            manifest = (self.tree / "custom-dependencies.tsv").read_text()
            self.assertEqual(len(manifest.splitlines()), len(self.dependencies) + 1)
            for kind, name, url, revision, path in self.dependencies:
                self.assertIn(f"{name}\t{url}\t{revision}\n", manifest)
        commands = (self.tree / "feeds-commands.log").read_text().splitlines()
        self.assertEqual(commands.count("update -i packages luci"), 2)

    def test_missing_or_invalid_localclash_luci_fails_without_breaking_installed(self):
        cases = (
            ("openwrt/luci-app-localclash/Makefile", None),
            ("openwrt/luci-app-localclash/root/usr/libexec/rpcd/localclash", None),
            ("openwrt/luci-app-localclash/Makefile", "PKG_NAME:=wrong-package\n"),
        )
        for relative, replacement in cases:
            with self.subTest(target=relative, replacement=replacement):
                self.prepare_packages()
                self.assert_success(self.run_script("04-prepare-packages.sh"))
                installed_makefile = self.tree / "package/custom/luci-app-localclash/Makefile"
                before = installed_makefile.read_bytes()
                fixture_file = self.tree / "test-fixtures/localclash-luci" / relative
                if replacement is None:
                    fixture_file.unlink()
                else:
                    fixture_file.write_text(replacement, encoding="utf-8")
                result = self.run_script("04-prepare-packages.sh")
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(installed_makefile.read_bytes(), before)

    def test_unexpected_feed_commit_and_failed_index_update_stop_setup(self):
        self.prepare_packages()
        self.write("feeds/mosdns/.test-revision", "0" * 40 + "\n")
        result = self.run_script("04-prepare-packages.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("expected", result.stderr)
        self.assertFalse((self.tree / "package/custom").exists())

        self.prepare_packages()
        result = self.run_script("04-prepare-packages.sh", TEST_FEEDS_STATUS="42")
        self.assertEqual(result.returncode, 42, result.stdout + result.stderr)
        self.assertFalse((self.tree / "package/custom").exists())

    def test_generated_config_unifies_openssl_and_checks_required_options(self):
        self.write("test-bin/make", "#!/bin/bash\nprintf '%s\\n' \"$@\" > make-args.log\n")
        self.assert_success(self.run_script("05-generate-config.sh", ROOTFS_PARTSIZE="2048"))
        self.assertEqual((self.tree / "make-args.log").read_text().splitlines(),
                         ["defconfig", "RECURSIVE_DEP_IS_ERROR=1"])
        config = (self.tree / ".config").read_text(encoding="utf-8")
        for expected in (
            "CONFIG_PACKAGE_luci-proto-wireguard=y",
            "CONFIG_PACKAGE_fwtool=y",
            "CONFIG_PACKAGE_jsonfilter=y",
            "CONFIG_PACKAGE_luci-app-homeproxy=y",
            "CONFIG_PACKAGE_luci-app-localclash=y",
            "CONFIG_PACKAGE_luci-app-mosdns=y",
            "CONFIG_PACKAGE_apk-openssl=y",
            "CONFIG_PACKAGE_apk-mbedtls=n",
            "CONFIG_PACKAGE_libustream-openssl=y",
            "CONFIG_PACKAGE_libustream-mbedtls=n",
            "CONFIG_LIBCURL_OPENSSL=y",
            "CONFIG_LIBCURL_MBEDTLS=n",
            "CONFIG_CCACHE=y",
            "CONFIG_TARGET_ROOTFS_PARTSIZE=2048",
            "CONFIG_TARGET_rockchip_armv8_DEVICE_friendlyarm_nanopi-r3s=y",
        ):
            self.assertIn(expected + "\n", config)
        self.assertNotIn("nikki", config)
        self.assertNotIn("mihomo-meta", config)

    def test_dropped_required_package_or_invalid_target_fails(self):
        self.write("test-bin/make", "#!/bin/bash\nsed -i '/^CONFIG_PACKAGE_luci-proto-wireguard=y$/d' .config\n")
        result = self.run_script("05-generate-config.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("luci-proto-wireguard", result.stderr)

        self.write("test-bin/make", "#!/bin/bash\nsed -i 's/^CONFIG_PACKAGE_libustream-mbedtls=n$/CONFIG_PACKAGE_libustream-mbedtls=y/' .config\n")
        mbedtls_result = self.run_script("05-generate-config.sh")
        self.assertNotEqual(mbedtls_result.returncode, 0)
        self.assertIn("libustream-mbedtls", mbedtls_result.stderr)

        self.write("test-bin/make", "#!/bin/bash\nexit 0\n")
        self.assertNotEqual(self.run_script("05-generate-config.sh", PROFILE="r3s\nCONFIG_BAD=y").returncode, 0)
        self.assertNotEqual(self.run_script("05-generate-config.sh", ROOTFS_PARTSIZE="0128").returncode, 0)

    def test_collect_release_includes_customer_dependencies_and_checksums(self):
        build = self.tree / "openwrt"
        output = build / "bin/targets/rockchip/armv8"
        output.mkdir(parents=True)
        self.write("test-bin/git", f'''#!/bin/bash
case "$3" in
    rev-parse) printf '%s\\n' '{REVISION}' ;;
    remote) printf '%s\\n' 'https://example.invalid/fixture.git' ;;
    *) exit 90 ;;
esac
''')
        self.write("openwrt/.config", "CONFIG_PACKAGE_luci=y\n")
        self.write("openwrt/.config.requested", "CONFIG_PACKAGE_luci=y\n")
        self.write("openwrt/custom-dependencies.tsv", "name\trepository\tcommit\n")
        for name in ("config.buildinfo", "feeds.buildinfo", "version.buildinfo"):
            self.write("openwrt/bin/targets/rockchip/armv8/" + name, "fixture metadata\n")
        self.write("openwrt/bin/targets/rockchip/armv8/profiles.json", "{}\n")
        self.write("openwrt/bin/targets/rockchip/armv8/openwrt-rockchip-armv8.manifest", "luci - fixture\n")
        for fs_type in ("squashfs", "ext4"):
            (output / f"openwrt-friendlyarm_nanopi-r3s-{fs_type}-sysupgrade.img.gz").write_bytes(b"fixture")
        (build / "pinned-sources/localclash-luci/.git").mkdir(parents=True)

        res = self.run_script(
            "07-collect-release.sh",
            GITHUB_WORKSPACE=shell_path(self.tree),
            GITHUB_ENV=shell_path(self.tree / "github.env"),
            GITHUB_RUN_ID="123456789",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_REPOSITORY="example/fixture",
            GITHUB_SHA=REVISION,
            BUILD_DIR=shell_path(build),
            REPO_BRANCH="v25.12.6",
            TARGET="rockchip",
            SUBTARGET="armv8",
            PROFILE="friendlyarm_nanopi-r3s",
            ROOTFS_PARTSIZE="4096",
        )
        self.assert_success(res)
        release = self.tree / "release_files"
        self.assertTrue((release / "custom-dependencies.tsv").is_file())
        self.assertIn(f"pinned-sources/localclash-luci\t{REVISION}\t",
                      (release / "source-revisions.tsv").read_text())
        self.assertIn("route=OpenWrt-Custom\n", (release / "build-info.txt").read_text())
        self.assertIn(f"OpenWrt-R3S-Custom-v25.12.6-{REVISION[:12]}-123456789.1",
                      (self.tree / "github.env").read_text())
        checked = set()
        for entry in (release / "sha256sums.txt").read_text().splitlines():
            digest, filename = entry[:64], entry[66:]
            self.assertEqual(hashlib.sha256((release / filename).read_bytes()).hexdigest(), digest)
            checked.add(filename)
        self.assertEqual(checked, {path.name for path in release.iterdir()} - {"sha256sums.txt"})


if __name__ == "__main__":
    unittest.main()
