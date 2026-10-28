#!/usr/bin/env python3
"""Capture isolated Debug macOS windows with cua-driver. PNGs require visual review.

Build a Debug app with PRODUCT_BUNDLE_IDENTIFIER=com.abcleg.GameLog.mac-review,
ad-hoc sign it, and place it at build/MacUIReview.app (or pass --app).
The fixture uses an in-memory library, separate preferences and test credentials.
"""
import argparse
import hashlib
import json
import plistlib
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_APP = ROOT / "build/MacUIReview.app"
BUNDLE = "com.abcleg.GameLog.mac-review"
AUXILIARY_PAGES = {"settings", "links", "review", "about"}
LIBRARY_TITLES = {"All Games", "全部游戏", "すべてのゲーム"}


def driver(command, arguments):
    result = subprocess.run(["cua-driver", command, json.dumps(arguments)],
                            capture_output=True, text=True, timeout=40)
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError:
        return {"error": result.stderr or result.stdout}


def review_windows(pid):
    return [window for window in driver("list_windows", {"pid": pid}).get("windows", [])
            if window["bounds"]["height"] > 150]


def page_window(windows, page):
    if page in AUXILIARY_PAGES:
        windows = [window for window in windows if window["title"] not in LIBRARY_TITLES]
        if not windows:
            raise RuntimeError(f"Auxiliary scene did not open: {page}")
    return max(windows, key=lambda window: window["bounds"]["width"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=DEFAULT_APP)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--languages", default="zh-Hans,en,ja")
    parser.add_argument("--pages", default="library:grid,library:squareGrid,library:list,detail,stats,settings,links,new-game,edit-game,completion,review,holdings,copy,share,rankings,groups,rename-group,group-picker,group-games,account,add-account,add-nintendo,add-xbox,about,cover-search,banner-search,crop,icon-crop,banner-crop,merge")
    parser.add_argument("--sizes", default="980x600,1180x760,1440x900")
    parser.add_argument("--appearance", choices=["light", "dark"], default="light")
    parser.add_argument("--scenario", choices=["standard", "empty", "missing-art", "linked-records"], default="standard")
    parser.add_argument("--provider", choices=["nintendo", "playstation", "xbox"], default="nintendo")
    parser.add_argument("--anchor", default="")
    parser.add_argument("--resize-auxiliary", action="store_true")
    parser.add_argument("--capture-all-windows", action="store_true")
    args = parser.parse_args()
    app = args.app.resolve()
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    debug_library = app / "Contents/MacOS/GameLog.debug.dylib"
    if (info.get("CFBundleIdentifier") != BUNDLE or not debug_library.is_file()
            or b"--gamelog-preview-demo" not in debug_library.read_bytes()):
        raise RuntimeError("Refusing to launch without the isolated bundle and Debug fixture")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    data = out / "data"
    data.mkdir(exist_ok=True)
    manifest = []
    executable = app / "Contents/MacOS/GameLog"
    (out / "session.json").write_text(json.dumps({
        "bundle": BUNDLE, "app": str(app), "library": "in-memory synthetic data",
        "debugLibrarySHA256": hashlib.sha256(debug_library.read_bytes()).hexdigest(),
        "appearance": args.appearance, "sizes": args.sizes, "anchor": args.anchor,
    }, indent=2) + "\n")
    for language in args.languages.split(","):
        for entry in args.pages.split(","):
            page, _, mode = entry.partition(":")
            mode = mode or "grid"
            # Single-dash AppKit preference arguments avoid positional open-file handling.
            command = [str(executable), "-gamelog-preview-demo", "YES", "-gamelog-test-root", str(data),
                       "-gamelog-preview-page", page, "-gamelog-preview-scenario", args.scenario,
                       "-gamelog-preview-provider", args.provider, "-gamelog-preview-anchor", args.anchor,
                       "-gamelog-preview-appearance", args.appearance, "-appLanguage", language,
                       "-customization.libraryViewMode", mode, "-customization.collectorMode", "YES",
                       "-customization.autoBackup", "NO", "-customization.autoMatchCover", "NO",
                       "-ApplePersistenceIgnoreState", "YES"]
            with (out / "runtime.log").open("a") as log:
                process = subprocess.Popen(command, stdout=log, stderr=log)
                try:
                    driver("bring_to_front", {"pid": process.pid})
                    time.sleep(3)
                    windows = []
                    for _ in range(8):
                        windows = review_windows(process.pid)
                        if windows:
                            break
                        driver("bring_to_front", {"pid": process.pid})
                        time.sleep(1)
                    if not windows:
                        raise RuntimeError(f"No review windows: {language} {page}")
                    front = page_window(windows, page)
                    driver("bring_to_front", {"pid": process.pid, "window_id": front["window_id"]})
                    time.sleep(2)
                    for size in args.sizes.split(","):
                        width, height = map(int, size.split("x"))
                        resize_target = (page_window(windows, page) if args.resize_auxiliary
                                         else max(windows, key=lambda window: window["bounds"]["width"]))
                        frame_args = {"pid": process.pid, "window_id": resize_target["window_id"],
                                      "x": 25, "y": 45, "width": width, "height": height}
                        geometry_result = driver("set_window_frame", frame_args)
                        time.sleep(.35)
                        current = review_windows(process.pid)
                        actual = next((item for item in current if item["window_id"] == resize_target["window_id"]), None)
                        if actual and actual["bounds"]["width"] != width:
                            # Reobserve before an idempotent retry; keep any genuine minimum-size clamp.
                            driver("bring_to_front", {"pid": process.pid, "window_id": actual["window_id"]})
                            geometry_result = driver("set_window_frame", frame_args)
                            current = review_windows(process.pid)
                        if not args.capture_all_windows:
                            current = [page_window(current, page)]
                        for index, window in enumerate(current):
                            suffix = "-anchor-" + args.anchor if args.anchor else ""
                            name = f"{language}-{page}-{mode}-{size}-{args.appearance}-{args.scenario}{suffix}-{index}"
                            target = out / (name + ".png")
                            target.unlink(missing_ok=True)
                            capture_args = {"pid": process.pid, "window_id": window["window_id"],
                                            "screenshot_out_file": str(target), "max_image_dimension": 0,
                                            "timeout_ms": 3000}
                            state = driver("get_window_state", capture_args)
                            if not target.exists():
                                # A SwiftUI transition can replace a native window after discovery.
                                refreshed = review_windows(process.pid)
                                if refreshed:
                                    window = page_window(refreshed, page)
                                    capture_args["window_id"] = window["window_id"]
                                    driver("bring_to_front", {"pid": process.pid, "window_id": window["window_id"]})
                                    state = driver("get_window_state", capture_args)
                            (out / (name + ".json")).write_text(json.dumps(state, ensure_ascii=False, indent=2))
                            manifest.append({"name": name, "page": page, "language": language, "mode": mode,
                                             "requestedSize": size, "bounds": window["bounds"], "title": window["title"],
                                             "image": str(target), "captured": target.exists(), "visuallyReviewed": False,
                                             "geometryResult": geometry_result})
                            (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
                            if not target.exists():
                                raise RuntimeError(f"Capture unavailable: {name}; see its JSON diagnostics")
                    print(f"Captured {language} {entry}", flush=True)
                finally:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()


if __name__ == "__main__":
    main()
