#!/bin/bash
# Saves real simulator screenshots to docs/screenshots. Needs Xcode 16 or later.
# Usage: ios/scripts/capture_screenshots.sh ["iPhone 16 Pro"]
set -euo pipefail
cd "$(dirname "$0")/../.."
DEVICE="${1:-iPhone 16 Pro}"
WORK="$(mktemp -d)"
TEST_RUNNER_CAPTURE_SCREENSHOTS=1 xcodebuild test -project ios/NovaBank-iOS/NovaBank.xcodeproj -scheme NovaBank \
  -destination "platform=iOS Simulator,name=$DEVICE" -only-testing:NovaBankUITests/ScreenshotTests -resultBundlePath "$WORK/result.xcresult" CODE_SIGNING_ALLOWED=NO
xcrun xcresulttool export attachments --path "$WORK/result.xcresult" --output-path "$WORK/out"
mkdir -p docs/screenshots
python3 - "$WORK/out" docs/screenshots <<'PY'
import json, pathlib, shutil, sys
source, target = map(pathlib.Path, sys.argv[1:])
for test in json.loads((source / "manifest.json").read_text()):
    for item in test["attachments"]:
        name = item["suggestedHumanReadableName"].split("_")[0]
        if name[:2].isdigit():
            shutil.copy(source / item["exportedFileName"], target / f"{name}.png")
            print("saved", target / f"{name}.png")
PY
