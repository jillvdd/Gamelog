#!/usr/bin/env python3
"""Capture real simulator UI for visual review; select the device pose in Device Hub first.

The Debug simulator fixture is required. This uses a separate app bundle, test
credential namespace and in-memory data. It never opens the production library.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import struct
import sys
import time

from preview_iphone_duo import app_sdk, device_provenance

BUNDLE = "com.abcleg.GameLog.ui-review"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--display", required=True, help="simctl display ID for the active screen")
    parser.add_argument("--pose", required=True, help="Actual pose selected in Device Hub, used as a label")
    parser.add_argument("--app", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--languages", default="zh-Hans,en,ja")
    parser.add_argument("--pages", default="library:wideCard,library:grid,library:list,detail,stats,settings,links,new-game,edit-game,completion,review,holdings,copy,share,rankings,groups,account,add-account,about")
    parser.add_argument("--anchor", default="", choices=["", "scores", "external-records", "details", "completions", "completion-scores"])
    parser.add_argument("--provider", choices=["nintendo", "playstation", "xbox"], default="nintendo")
    parser.add_argument("--carousel-page", type=int, default=0, choices=range(5))
    parser.add_argument("--appearance", default="light", choices=["light", "dark"])
    parser.add_argument("--text-size", default="large")
    parser.add_argument("--scenario", default="standard", choices=["standard", "empty", "missing-art", "linked-records"])
    parser.add_argument("--settle", type=float, default=5)
    args = parser.parse_args()
    env = dict(os.environ, DEVELOPER_DIR=os.environ.get("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer"))
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)

    def run(*command):
        return subprocess.run(command, env=env, check=True, capture_output=True, text=True, timeout=90).stdout.strip()

    inventory = json.loads(run("xcrun", "simctl", "list", "-j"))
    device, runtime = device_provenance(inventory, args.device)
    args.device = device["udid"]
    if args.app:
        app_sdk(args.app.resolve(), device, BUNDLE)
        run("xcrun", "simctl", "install", args.device, str(args.app.resolve()))
    installed_app = Path(run("xcrun", "simctl", "get_app_container", args.device, BUNDLE, "app"))
    sdk = app_sdk(installed_app, device, BUNDLE)
    container = run("xcrun", "simctl", "get_app_container", args.device, BUNDLE, "data")
    run("xcrun", "simctl", "ui", args.device, "appearance", args.appearance)
    run("xcrun", "simctl", "ui", args.device, "content_size", args.text_size)
    manifest = []
    for language in args.languages.split(","):
        for entry in args.pages.split(","):
            page, _, mode = entry.partition(":")
            mode = mode or "wideCard"
            name = f"{args.pose}-{language}-{page}-{mode}-{args.appearance}-{args.text_size}-{args.scenario}" + (f"-carousel{args.carousel_page}" if args.carousel_page else "")
            if args.anchor: name += "-anchor-" + args.anchor
            command = ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, BUNDLE,
                       "--gamelog-preview-demo", "--gamelog-preview-page", page,
                       "--gamelog-preview-scenario", args.scenario,
                       "--gamelog-preview-provider", args.provider,
                       "--gamelog-preview-anchor", args.anchor,
                       "--gamelog-test-root", container,
                       "-appLanguage", language, "-customization.libraryViewMode", mode,
                       "-customization.collectorMode", "YES", "-customization.autoBackup", "NO",
                       "-customization.autoMatchCover", "NO", "-debugCarouselPage", str(args.carousel_page)]
            run(*command)
            # Allow the launch gate, navigation and native sheet transition to finish.
            # Every resulting image still requires visual inspection; elapsed time is not a pass.
            time.sleep(max(args.settle, 8 if page == "share" or not manifest else 3))
            target = out / (name + ".png")
            run("xcrun", "simctl", "io", args.device, "screenshot", f"--display={args.display}", str(target))
            width, height = struct.unpack(">II", target.read_bytes()[16:24])
            manifest.append({"pixelWidth": width, "pixelHeight": height, "name": name, "page": page, "language": language, "viewMode": mode,
                             "appearance": args.appearance, "textSize": args.text_size,
                             "anchor": args.anchor, "scenario": args.scenario, "provider": args.provider, "pose": args.pose, "display": args.display,
                             "image": str(target), "visuallyReviewed": False,
                             "runtime": runtime, "builtSDK": sdk, "deviceUDID": args.device})
            (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
            print(f"Captured {name}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
