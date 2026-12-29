"""Exercise the OEM lane of tooling/build-apk.sh with a fake Flutter and fake specs tools.

The real sdkwork-specs tools are Node programs; these tests stand in tiny Node
fixtures so the shell's domain requirement, carrier flag, isolated output path,
and pre/post artifact gate ordering are covered without Flutter or Gradle.
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parent.parent
BASH = os.environ.get("BASH") or shutil.which("bash") or "bash"


def bash_path(path):
    """Return a path Git Bash can open when the suite runs on Windows."""
    text = Path(path).resolve().as_posix()
    if os.name != "nt":
        return text
    drive, _, rest = text.partition(":")
    return f"/{drive.lower()}{rest}" if rest.startswith("/") else text


def fake_tool(name, body):
    return f"""import {{ appendFileSync, mkdirSync, writeFileSync }} from 'node:fs';
import path from 'node:path';
const args = process.argv.slice(2);
const log = process.env.RUNTIME_GATE_TEST_OEM_LOG;
const value = (flag) => {{
  const index = args.indexOf(flag);
  return index >= 0 ? args[index + 1] : '';
}};
appendFileSync(log, JSON.stringify({{ tool: '{name}', args }}) + '\\n');
{body}
"""


class BuildApkOemTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="build-apk-oem-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "tooling").mkdir()
        (self.root / "app").mkdir()
        (self.root / "etc/oem").mkdir(parents=True)
        (self.root / "app/pubspec.yaml").write_text("version: 1.0.0+1\n")
        for name in ("build-apk.sh", "build_number.py"):
            shutil.copy2(ROOT / "tooling" / name, self.root / "tooling" / name)
        for relative in ("runtime/tawcroot/build.py", "runtime/root-pty/build.py"):
            script = self.root / relative
            script.parent.mkdir(parents=True, exist_ok=True)
            script.write_text("import sys\nsys.exit(0)\n")

        self.log_file = self.root / "oem-calls.jsonl"
        specs = self.root / "specs/tools"
        specs.mkdir(parents=True)
        (specs / "oem-build-context.mjs").write_text(fake_tool("context", ""))
        (specs / "release-access-token-hook.mjs").write_text(fake_tool("hook", ""))
        (specs / "prepare-flutter-oem-build.mjs").write_text(fake_tool("prepare", """
if (args.includes('--cleanup')) process.exit(0);
const profile = value('--profile');
const app = value('--app-root') || 'app';
const root = value('--root') || process.cwd();
const envFile = path.join(root, app, 'env', `sdkwork.${profile}.json`);
mkdirSync(path.dirname(envFile), { recursive: true });
writeFileSync(envFile, '{}');
mkdirSync(path.join(root, app, 'assets/sdkwork'), { recursive: true });
writeFileSync(path.join(root, app, 'assets/sdkwork/oem-build-record.json'), '{}');
writeFileSync(path.join(root, app, 'assets/sdkwork/oem-runtime-env.json'), '{}');
"""))
        (specs / "check-flutter-oem-artifact.mjs").write_text(fake_tool("check", """
process.stdout.write(JSON.stringify({ ok: true, artifact: value('--artifact') }));
"""))

        (self.root / "etc/oem/oem.catalog.json").write_text(json.dumps({
            "schemaVersion": 1,
            "kind": "sdkwork.oem.catalog",
            "default": "birdcoder",
            "oems": {"birdcoder": {"label": "BirdCoder", "binding": "birdcoder/oem.json"}},
        }))
        (self.root / "etc/client-env.materialization.json").write_text(json.dumps({
            "schemaVersion": 1,
            "kind": "sdkwork.client-env-materialization",
            "profiles": ["standalone.production"],
            "surfaces": [{
                "id": "test-flutter",
                "root": "app",
                "format": "flutter",
                "runtimeTarget": "flutter-android",
            }],
        }))

        tools = self.root / "bin"
        tools.mkdir()
        flutter = tools / "flutter"
        flutter.write_text(f"#!{sys.executable}\n" + '''import json, os, pathlib, sys
args = sys.argv[1:]
with open(os.environ['RUNTIME_GATE_TEST_CALLS'], 'a') as out:
    out.write(json.dumps(args) + '\\n')
flavor = args[args.index('--flavor') + 1]
mode = next((arg[2:] for arg in reversed(args) if arg in ('--release', '--debug', '--profile')), 'release')
apk = pathlib.Path('build/app/outputs/flutter-apk') / f'app-{flavor}-{mode}.apk'
apk.parent.mkdir(parents=True, exist_ok=True)
apk.write_bytes(b'fake APK: OEM shell flow only')
''')
        flutter.chmod(0o755)
        aapt = tools / "aapt2"
        aapt.write_text(f"#!{sys.executable}\n" + '''print("package: name='fixture' versionCode='10251234' versionName='1.0.0'")
''')
        aapt.chmod(0o755)
        self.calls_file = self.root / "flutter-calls.jsonl"
        self.env = dict(
            os.environ,
            PATH=str(tools) + os.pathsep + os.environ["PATH"],
            SDKWORK_SPECS_ROOT=bash_path(self.root / "specs"),
            RUNTIME_GATE_TEST_CALLS=str(self.calls_file),
            RUNTIME_GATE_TEST_OEM_LOG=str(self.log_file),
        )
        self.env.pop("SDKWORK_OEM_DOMAIN", None)

    def run_script(self, *args):
        self.log_file.unlink(missing_ok=True)
        self.calls_file.unlink(missing_ok=True)
        return subprocess.run(
            [BASH, bash_path(self.root / "tooling/build-apk.sh"), "--keep-daemon",
             "--build-name", "1.0.0", "-n", "10251234", *args],
            cwd=str(self.root), env=self.env, capture_output=True, text=True,
            encoding="utf-8", errors="replace", timeout=30,
        )

    def oem_calls(self):
        if not self.log_file.exists():
            return []
        return [json.loads(line) for line in self.log_file.read_text().splitlines()]

    def test_oem_root_requires_an_explicit_domain_before_building(self):
        result = self.run_script("--debug")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("an OEM domain is required", result.stderr)
        self.assertEqual(self.oem_calls(), [])
        self.assertFalse(self.calls_file.exists())

    def test_domain_build_uses_carrier_flag_isolates_output_and_verifies_artifact(self):
        result = self.run_script("--debug", "--oem-domain", "birdcoder.com")
        self.assertEqual(result.returncode, 0, result.stderr)
        flutter_args = json.loads(self.calls_file.read_text().splitlines()[0])
        self.assertIn("--dart-define-from-file=env/sdkwork.standalone.production.json", flutter_args)
        art = self.root / (
            "dist/oem/birdcoder.com/standalone.production/test-flutter/"
            "birdcoder.com-1.0.0-arm64-debug.apk"
        )
        self.assertTrue(art.is_file())
        self.assertTrue(art.with_suffix(".oem.json").is_file())
        tools = [call["tool"] for call in self.oem_calls()]
        self.assertEqual(tools[0], "prepare")
        self.assertEqual(tools[1], "check")
        self.assertEqual(tools[-1], "prepare")
        self.assertIn("--cleanup", self.oem_calls()[-1]["args"])
        check = self.oem_calls()[1]["args"]
        artifact_arg = check[check.index("--artifact") + 1]
        self.assertEqual(Path(artifact_arg).resolve(), art.resolve())
        self.assertIn("birdcoder.com", check)
        self.assertIn("standalone.production", check)

    def test_dry_run_checks_context_and_token_hook_then_prints_oem_command(self):
        result = self.run_script("--debug", "--dry-run", "--oem-domain", "birdcoder.com")
        self.assertEqual(result.returncode, 0, result.stderr)
        tools = [call["tool"] for call in self.oem_calls()]
        self.assertEqual(tools, ["context", "hook"])
        self.assertIn("--check", self.oem_calls()[0]["args"])
        self.assertIn(
            "--dart-define-from-file=env/sdkwork.standalone.production.json",
            result.stdout,
        )


if __name__ == "__main__":
    unittest.main()
