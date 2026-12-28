#!/usr/bin/env python3
"""Archive mySportly with a date-based build number. Upload remains a separate step."""

import argparse
from datetime import date
from pathlib import Path
import plistlib
import subprocess


ROOT = Path(__file__).resolve().parents[1]
ARCHIVES = Path.home() / "Library/Developer/Xcode/Archives"
BUNDLE = "app.iska.mysportly"


def next_build(today, archives, highest):
    # Xcode may accept an unused but lower number. Check every local build,
    # not just the most recent upload, and include the App Store Connect high.
    for info in archives.glob("*/mySportly*.xcarchive/Info.plist"):
        with info.open("rb") as stream:
            app = plistlib.load(stream).get("ApplicationProperties", {})
        if app.get("CFBundleIdentifier") == BUNDLE:
            number = str(app["CFBundleVersion"]).split(".")[0]
            highest = max(highest, int(number))
    return max(int(today.strftime("%Y%m%d")) * 100 + 1, highest + 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--highest-build", type=int, default=0,
                        help="Highest existing build in App Store Connect, including uploads from other Macs")
    parser.add_argument("--print-number", action="store_true", help="Preview the number without archiving")
    parser.add_argument("--work-dir", type=Path, help="Optional scratch location for build files and packages")
    args = parser.parse_args()
    today = date.today()
    number = str(next_build(today, ARCHIVES, args.highest_build))
    if args.print_number:
        print(number)
        return

    destination = ARCHIVES / today.isoformat() / f"mySportly-{number}.xcarchive"
    if destination.exists():
        parser.error(f"Archive already exists at {destination}")
    options = []
    if args.work_dir:
        work = args.work_dir.resolve()
        options = ["-derivedDataPath", str(work / "xcode"),
                   "-clonedSourcePackagesDirPath", str(work / "packages")]
    subprocess.run([
        "xcodebuild", "-project", "mySportly.xcodeproj", "-scheme", "mySportly",
        "-configuration", "Release", "-destination", "generic/platform=iOS",
        "-archivePath", str(destination), "-onlyUsePackageVersionsFromResolvedFile",
        "-allowProvisioningUpdates", "-jobs", "1", *options,
        "COMPILER_INDEX_STORE_ENABLE=NO", "OTHER_SWIFT_FLAGS=$(inherited) -num-threads 1 -j1",
        f"CURRENT_PROJECT_VERSION={number}", "archive"
    ], cwd=ROOT, check=True)

    with (destination / "Info.plist").open("rb") as stream:
        app = plistlib.load(stream)["ApplicationProperties"]
    if app["CFBundleIdentifier"] != BUNDLE or str(app["CFBundleVersion"]) != number:
        raise SystemExit("Unexpected app or build number. Check the archive before uploading.")
    print(destination)


if __name__ == "__main__":
    main()
