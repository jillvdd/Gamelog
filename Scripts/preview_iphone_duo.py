#!/usr/bin/env python3
"""Build and open an isolated GameLog preview. Defaults to an actual iPhone Duo.

Requires Xcode 27.1 + its iOS runtime for Duo. --device UDID explicitly selects
another installed simulator for baseline checks; it does not emulate a fold.
"""
import argparse
import json
import os
import plistlib
import re
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = "com.abcleg.GameLog.adaptive-preview"


def device_provenance(inventory, udid):
    """Find the selected device and its runtime, including explicit UDIDs."""
    devices = [(device, runtime) for runtime, group in inventory["devices"].items()
               for device in group if device.get("isAvailable", True)]
    if udid.lower() == "booted":
        matches = [(device, runtime) for device, runtime in devices if device.get("state") == "Booted"]
        if len(matches) != 1:
            raise RuntimeError(f"Expected exactly one booted simulator; found {len(matches)}.")
        return matches[0]
    for device, runtime in devices:
        if device["udid"].lower() == udid.lower():
            return device, runtime
    raise RuntimeError(f"Simulator {udid} was not found in the selected Xcode inventory.")


def app_sdk(app, device, expected_bundle=None):
    """Read the built app's SDK, and require the native Duo SDK for Duo."""
    with (app / "Info.plist").open("rb") as info:
        metadata = plistlib.load(info)
    sdk = metadata.get("DTSDKName")
    if expected_bundle and metadata.get("CFBundleIdentifier") != expected_bundle:
        raise RuntimeError(f"Expected bundle {expected_bundle}, got {metadata.get('CFBundleIdentifier')!r} in {app}.")
    if "iphone-duo" in device.get("deviceTypeIdentifier", "").lower():
        match = re.fullmatch(r"iphonesimulator(\d+)(?:\.(\d+))?(?:\.\d+)*", sdk or "")
        if not match or (int(match[1]), int(match[2] or 0)) < (27, 1):
            raise RuntimeError(f"Duo native verification requires an app built with iOS Simulator SDK 27.1 or newer; {app} has DTSDKName={sdk!r}.")
    return sdk


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--developer", type=Path, help="Xcode.app/Contents/Developer")
    parser.add_argument("--device", help="Explicit simulator UDID for a baseline check")
    parser.add_argument("--detail", action="store_true", help="Open the sample game's details")
    parser.add_argument("--no-open", action="store_true", help="Leave host UI launch to the caller")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    developer = args.developer or os.environ.get("DEVELOPER_DIR")
    if not developer:
        candidates = [Path("/Applications/Xcode.app/Contents/Developer"),
                      Path.home() / "Downloads/Xcode-beta.app/Contents/Developer"]
        versions = []
        for candidate in candidates:
            if candidate.exists():
                version = subprocess.check_output([str(candidate / "usr/bin/xcodebuild"), "-version"], text=True)
                number = tuple(map(int, version.splitlines()[0].split()[-1].split(".")))
                versions.append((number, candidate))
        if not versions:
            raise RuntimeError("找不到 Xcode；请用 --developer 指定其 Developer 目录。")
        developer = max(versions)[1]
    developer = Path(developer).resolve()
    env = dict(os.environ, DEVELOPER_DIR=str(developer))

    def run(command, **kwargs):
        return subprocess.run(command, env=env, cwd=ROOT, check=True, timeout=600, **kwargs)

    version = run(["xcrun", "xcodebuild", "-version"], capture_output=True, text=True).stdout.strip()
    inventory = json.loads(run(["xcrun", "simctl", "list", "-j"], capture_output=True, text=True).stdout)
    devices = [device for group in inventory["devices"].values() for device in group if device.get("isAvailable")]
    if args.device:
        selected, _ = device_provenance(inventory, args.device)
    else:
        duo_devices = [device for device in devices
                       if "iphone-duo" in device.get("deviceTypeIdentifier", "").lower()]
        selected = next((device for device in duo_devices
                         if device["name"] == "GameLog iPhone Duo Preview"), None)
        selected = selected or next(iter(duo_devices), None)
        if not selected:
            # A device type can be installed without an existing simulator instance.
            device_type = next((item for item in inventory["devicetypes"]
                                if "iphone-duo" in item["identifier"].lower()), None)
            if device_type:
                runtime = next((item for item in reversed(inventory["runtimes"])
                                if item.get("isAvailable") and any(
                                    kind["identifier"] == device_type["identifier"]
                                    for kind in item.get("supportedDeviceTypes", []))), None)
                if runtime:
                    udid = run(["xcrun", "simctl", "create", "GameLog iPhone Duo Preview",
                                device_type["identifier"], runtime["identifier"]],
                               capture_output=True, text=True).stdout.strip()
                    selected = {"udid": udid, "name": "GameLog iPhone Duo Preview", "state": "Shutdown",
                                "deviceTypeIdentifier": device_type["identifier"]}
                    inventory["devices"].setdefault(runtime["identifier"], []).append(selected)
    if not selected:
        runtimes = ", ".join(item["version"] for item in inventory["runtimes"] if item.get("isAvailable"))
        raise RuntimeError(f"未找到{'指定设备' if args.device else 'iPhone Duo 设备类型及可用 runtime'}。\n"
                           f"当前工具链：{version}；可用 iOS runtime：{runtimes}。\n"
                           "Duo 验证需要 Xcode 27.1 或更高版本及对应 iOS runtime。")
    selected, runtime = device_provenance(inventory, selected["udid"])
    out = (args.output or Path(tempfile.mkdtemp(prefix="GameLog-adaptive-preview-"))).resolve()
    out.mkdir(parents=True, exist_ok=True)
    print(f"{version}\nPreview: {selected['name']} / {selected['udid']}\nOutput: {out}", flush=True)
    with (out / "build.log").open("wb") as log:
        run(["xcrun", "xcodebuild", "-project", "GameLog.xcodeproj", "-scheme", "GameLog-iOS",
             "-configuration", "Debug", "-destination", "generic/platform=iOS Simulator",
             "-derivedDataPath", str(out / "build"), "CODE_SIGNING_ALLOWED=NO",
             f"PRODUCT_BUNDLE_IDENTIFIER={BUNDLE}", "INFOPLIST_KEY_CFBundleDisplayName=GameLog Preview", "build"],
            stdout=log, stderr=subprocess.STDOUT)
    app = out / "build/Build/Products/Debug-iphonesimulator/GameLog.app"
    if not app.exists():
        raise RuntimeError(f"构建没有生成预期 app；查看 {out / 'build.log'}")
    sdk = app_sdk(app, selected)
    udid = selected["udid"]
    if selected["state"] != "Booted":
        run(["xcrun", "simctl", "boot", udid])
    run(["xcrun", "simctl", "bootstatus", udid, "-b"])
    run(["xcrun", "simctl", "install", udid, str(app)])
    container = run(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "data"],
                    capture_output=True, text=True).stdout.strip()
    arguments = ["--gamelog-preview-demo", "--gamelog-test-root", container,
                 "-customization.libraryViewMode", "wideCard"]
    if args.detail:
        arguments.append("--gamelog-preview-detail")
    run(["xcrun", "simctl", "launch", "--terminate-running-process", udid, BUNDLE] + arguments)
    if not args.no_open:
        hub = developer.parent / "Applications/DeviceHub.app"
        simulator = developer / "Applications/Simulator.app"
        if hub.exists():
            run(["open", "-a", str(hub)])
        else:
            run(["open", "-a", str(simulator) if simulator.exists() else "Simulator",
                 "--args", "-CurrentDeviceUDID", udid])
    (out / "session.json").write_text(json.dumps({"toolchain": version, "device": selected,
        "runtime": runtime, "builtSDK": sdk, "bundle": BUNDLE, "demo": "in-memory synthetic data", "detail": args.detail}, indent=2) + "\n")
    print("已打开独立预览；示例游戏保存在内存中，不读取真实游戏库。", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
