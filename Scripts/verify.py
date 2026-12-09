#!/usr/bin/env python3
"""Compile current sources, run isolated regressions, optionally build both apps.

Usage: python3 Scripts/verify.py --build
       python3 Scripts/verify.py --suite safety --output /tmp/gamelog-check
Keychain tests use an in-memory Security replacement, never the login keychain.
"""
import argparse
import collections
import json
import os
import plistlib
import uuid
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
SUITES = {"score": "ScoreMathSelftest", "rich": "RichReviewTest", "data": "DataSmokeTest",
          "share": "ShareRenderTest", "keychain": "KeychainSelftest",
          "keychain-faults": "KeychainFaultTest", "safety": "SafetyRegression",
          "layout": "AdaptiveLayoutTest", "artwork": "ArtworkDownloadTest",
          "currency": "CollectorCurrencyTest", "recovery-store": "StartupRecoveryStoreTest",
          "recovery-import": "StartupRecoveryImporterTest", "media": "MediaStoreTest",
          "archive-v2": "BackupArchiveV2Test", "transfer": "CrossDeviceTransferTest",
          "transfer-merge": "TransferMergeTest"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", action="append", choices=SUITES)
    parser.add_argument("--build", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    out = (args.output or Path(tempfile.mkdtemp(prefix="GameLog-verify-"))).resolve()
    out.mkdir(parents=True, exist_ok=True)
    home = out / "isolated-home"
    home.mkdir(exist_ok=True)
    developer = os.environ.get("DEVELOPER_DIR")
    if developer:
        developer = Path(developer)
    else:
        candidates: list[Path] = []
        try:
            selected = subprocess.check_output(["xcode-select", "-p"], text=True, stderr=subprocess.DEVNULL).strip()
            if selected:
                candidates.append(Path(selected))
        except (subprocess.SubprocessError, OSError):
            pass
        candidates.append(Path("/Applications/Xcode.app/Contents/Developer"))
        candidates.append(Path.home() / "Downloads/Xcode-beta.app/Contents/Developer")
        developer = next(
            (p for p in candidates if (p / "Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc").exists()
             and (not args.build or (p / "usr/bin/xcodebuild").exists())),
            None,
        )
        if developer is None:
            raise SystemExit("No valid Xcode Developer directory found; set DEVELOPER_DIR.")
    swift = developer / "Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    sdk = developer / "Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    plugins = developer / "Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins"
    env = dict(os.environ, DEVELOPER_DIR=str(developer), CFFIXED_USER_HOME=str(home), GAMELOG_TEST_MODE="1")
    results = {}

    def run(label, command, timeout=600):
        log = out / (label + ".log")
        with log.open("wb") as stream:
            process = subprocess.run(command, cwd=ROOT, env=env, stdout=stream, stderr=subprocess.STDOUT, timeout=timeout)
        text = log.read_text(errors="replace")
        if process.returncode:
            print(text[-6000:], flush=True)
            raise RuntimeError(f"{label}: exit {process.returncode}; {log}")
        return text

    for key in args.suite or SUITES:
        suite = SUITES[key]
        entry = ROOT / "Scripts" / suite / "main.swift"
        if key == "score":
            sources = [ROOT / "GameLog/Support/ScoreMath.swift", entry]
        elif key == "layout":
            sources = [ROOT / "GameLog/Support/AdaptiveLayout.swift", entry]
        elif key == "artwork":
            sources = [ROOT / "GameLog/Support/BoundedImageDownload.swift", entry]
        elif key == "currency":
            sources = [ROOT / "GameLog/Support/CollectorCurrency.swift", ROOT / "GameLog/Support/PriceFormat.swift", entry]
        elif key == "recovery-store":
            sources = [ROOT / "GameLog/Support/AtomicFile.swift", ROOT / "GameLog/Support/StartupRecoveryStore.swift", entry]
        elif key in ("keychain", "keychain-faults"):
            sources = [entry, ROOT / "Scripts/Support/MemorySecurity.swift", ROOT / "GameLog/Support/KeychainStore.swift"]
        elif key in ("safety", "recovery-import", "media", "archive-v2", "transfer", "transfer-merge"):
            sources = [entry, ROOT / "Scripts/Support/MemorySecurity.swift"] + sorted(p for p in (ROOT / "GameLog").rglob("*.swift") if p.name != "GameLogApp.swift")
        else:
            content = entry.read_text()
            header = content[:re.search(r"^import ", content, re.M).start()]
            sources = [ROOT / path for path in dict.fromkeys(re.findall(r"(?:Scripts|GameLog)/[\w/+.-]+\.swift", header))]
            extra = ["BackupDirty", "StoreLocation", "CollectorCurrency", "BoundedImageDownload", "AtomicFile", "MediaStore"]
            if key == "data":
                extra += ["AtomicFile", "NumericInput", "BackupValidation", "LibraryIOGate"]
            sources += [ROOT / f"GameLog/Support/{name}.swift" for name in extra]
        binary = out / suite
        command = [str(swift), "-sdk", str(sdk), "-plugin-path", str(plugins),
                   "-module-cache-path", str(out / "module-cache"), "-o", str(binary)]
        if key in ("safety", "recovery-import", "media", "archive-v2", "transfer", "transfer-merge"):
            command.append("-lz")
        if key == "recovery-import":
            command.append("-DDEBUG")
        if key == "artwork":
            command.append("-parse-as-library")
        run(suite + "-compile", command + list(map(str, dict.fromkeys(sources))))
        suite_home = Path(tempfile.mkdtemp(prefix=suite + "-", dir=home))
        env["CFFIXED_USER_HOME"] = str(suite_home)
        run_command = [str(binary)]
        if key in ("recovery-import", "safety"):
            # CFFIXED_USER_HOME isolates files, but cfprefsd uses the application ID.
            bundle = out / (suite + ".app") / "Contents"
            executable = bundle / "MacOS" / suite
            executable.parent.mkdir(parents=True, exist_ok=True)
            binary.replace(executable)
            domain = "safetytest" if key == "safety" else "recoverytest"
            bundle_id = f"org.gamelog.{domain}.{uuid.uuid4().hex}"
            (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": bundle_id, "CFBundleExecutable": suite, "CFBundlePackageType": "APPL"}))
            env["GAMELOG_TEST_BUNDLE_ID"] = bundle_id
            run_command = [str(executable)]
            if key == "recovery-import":
                run_command += ["--gamelog-test-root", str(suite_home)]
        text = run(suite + "-run", run_command, timeout=600)
        passed = len(re.findall(r"^PASS", text, re.M))
        failed = len(re.findall(r"^FAIL", text, re.M))
        if failed:
            raise RuntimeError(f"{suite}: {failed} failed assertions")
        results[suite] = {"exitCode": 0, "passLines": passed, "failLines": failed}
        detail = f"{passed} PASS / {failed} FAIL" if passed else "completed successfully (assertion count not reported)"
        print(f"{suite}: {detail}", flush=True)

    resources = {}
    for language in ("zh-Hans", "en", "ja"):
        path = ROOT / f"GameLog/Resources/{language}.lproj/Localizable.strings"
        pairs = re.findall(r'^\s*"([^"\n]+)"\s*=\s*"((?:[^"\\]|\\.)*)";', path.read_text(), re.M)
        if len(pairs) != len(dict(pairs)):
            raise RuntimeError(f"duplicate localization keys: {language}")
        resources[language] = dict(pairs)
        run("strings-" + language, ["plutil", "-lint", str(path)])
    keys = set(resources["en"])
    for language, values in resources.items():
        if set(values) != keys:
            raise RuntimeError(f"localization key mismatch: {language}")
    for path in (ROOT / "GameLog").rglob("*.swift"):
        for key in re.findall(r'(?:L10n\.tr|LText)\(\s*"([^"\n]+)"', path.read_text()):
            if "\\(" not in key and key not in keys:
                raise RuntimeError(f"missing localization key {key}: {path}")
    fmt = re.compile(r"%(?!%)(?:\d+\$)?[-+0# ]*\d*(?:\.\d+)?(?:ll|l|hh|h|z|t|j)?[@diuoxXfFeEgGcCsSpaA]")
    for key in keys:
        placeholders = [collections.Counter(re.sub(r"%\d+\$", "%", value) for value in fmt.findall(resources[l][key]))
                        for l in resources]
        if any(value != placeholders[0] for value in placeholders):
            raise RuntimeError(f"format placeholder mismatch: {key}")
    results["localization"] = {"keysPerLanguage": len(keys), "missing": 0}
    if args.build:
        for name, scheme, destination in [("mac", "GameLog", "platform=macOS"),
                                          ("ios", "GameLog-iOS", "generic/platform=iOS Simulator")]:
            run("build-" + name, ["xcodebuild", "-project", "GameLog.xcodeproj", "-scheme", scheme,
                "-configuration", "Debug", "-destination", destination,
                "-derivedDataPath", str(out / ("build-" + name)), "CODE_SIGNING_ALLOWED=NO", "build"])
            results["build-" + name] = "succeeded"
            print(f"{name}: BUILD SUCCEEDED", flush=True)
    (out / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n")
    print(f"Verified results: {out / 'results.json'}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
