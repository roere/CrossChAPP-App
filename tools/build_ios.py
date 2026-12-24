"""Local iOS preflight/build; versions always come from pubspec.yaml.

No uploads, automatic enrollment, signing changes or Android-feed mutations.
A successful build is not a functional iOS release approval.
"""

import argparse
import json
import platform
import plistlib
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def version(root: Path) -> tuple[str, str]:
    match = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$",
                      (root / "pubspec.yaml").read_text(), re.MULTILINE)
    if not match or int(match[2]) < 1:
        raise ValueError("pubspec.yaml requires major.minor.patch+positiveBuild")
    return match[1], match[2]


def check_sources(root: Path) -> dict:
    name, build = version(root)
    with (root / "ios/Runner/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if (info.get("CFBundleShortVersionString") != "$(FLUTTER_BUILD_NAME)"
            or info.get("CFBundleVersion") != "$(FLUTTER_BUILD_NUMBER)"):
        raise ValueError("iOS must use the shared Flutter version variables")
    # Compare an existing published Android artifact of the same version. New
    # development versions may legitimately be ahead of the published channel.
    manifest_path = root / "releases/bni-app-update.json"
    published = None
    if manifest_path.exists():
        published = json.loads(manifest_path.read_text())
        if ((published.get("versionName") == name)
                != (published.get("versionCode") == int(build))):
            raise ValueError("Android and iOS version/build pairing differs")
    return {"versionName": name, "versionCode": int(build),
            "sharedVersionSource": "pubspec.yaml",
            "publishedAndroidMatches": bool(published
                and published.get("versionName") == name
                and published.get("versionCode") == int(build))}


def verify_bundle(root: Path, bundle: Path) -> dict:
    name, build = version(root)
    with (bundle / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if (info.get("CFBundleShortVersionString") != name
            or str(info.get("CFBundleVersion")) != build):
        raise ValueError("Built iOS app differs from the shared Android/iOS version")
    if info.get("CFBundleDisplayName") != "CrossChAPP":
        raise ValueError("Built app has an unexpected display name")
    return {"bundle": str(bundle), "bundleId": info.get("CFBundleIdentifier"),
            "versionName": name, "versionCode": int(build)}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=["check", "simulator", "unsigned"], default="check")
    parser.add_argument("--flutter", default="flutter")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    report = {"nativeBuildVerified": False, "nativeTestsRun": False,
              "releaseApproved": False, "host": platform.system()}
    status = 2
    try:
        report.update(check_sources(ROOT))
        report["macOSAvailable"] = platform.system() == "Darwin"
        report["xcodebuildAvailable"] = shutil.which("xcodebuild") is not None
        report["flutterAvailable"] = shutil.which(args.flutter) is not None
        if not (report["macOSAvailable"] and report["xcodebuildAvailable"]):
            report["status"] = "BLOCKED_MACOS_XCODE"
        elif not report["flutterAvailable"]:
            report["status"] = "BLOCKED_FLUTTER"
        else:
            subprocess.run(["xcodebuild", "-version"], check=True)
            if args.mode == "check":
                report["status"] = "BUILD_TOOLS_AVAILABLE"
            else:
                name, build = version(ROOT)
                command = [args.flutter, "build", "ios",
                           "--build-name", name, "--build-number", build]
                command += (["--simulator", "--debug"] if args.mode == "simulator"
                            else ["--release", "--no-codesign"])
                subprocess.run(command, cwd=ROOT, check=True)
                folder = "iphonesimulator" if args.mode == "simulator" else "iphoneos"
                report["artifact"] = verify_bundle(ROOT, ROOT / "build/ios" / folder / "Runner.app")
                report["nativeBuildVerified"] = True
                report["status"] = "BUILT_SIMULATOR" if args.mode == "simulator" else "BUILT_UNSIGNED_NOT_INSTALLABLE"
            status = 0
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        report["status"] = "FAILED"
        report["error"] = str(error)
        status = 1
    rendered = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered)
    print(rendered, end="")
    return status


if __name__ == "__main__":
    raise SystemExit(main())
