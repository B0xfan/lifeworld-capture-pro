#!/bin/zsh
# The one local step for LifeWorld Voice: sign the release build with the Apple developer team in iPhone/project.yml
# and install it on the paired iPhone. Background priority, one job, 20 minute limit. Usage: scripts/install-iphone.sh
set -euo pipefail
cd "$(dirname "$0")/.."
DD="${TMPDIR:-/tmp}/lifeworldvoice-iphone-dd"
perl -e 'alarm 1200; exec @ARGV' taskpolicy -b nice -n 19 xcodebuild build -project iPhone/LifeWorldVoice.xcodeproj -scheme LifeWorldVoice \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$DD" -allowProvisioningUpdates -jobs 1 -quiet
APP="$DD/Build/Products/Release-iphoneos/LifeWorldVoice.app"
J="$(mktemp)"; xcrun devicectl list devices --json-output "$J" >/dev/null
DEVICE="$(python3 -I -c '
import json,sys
d=[x for x in json.load(open(sys.argv[1]))["result"]["devices"] if x["hardwareProperties"].get("platform")=="iOS" and x["hardwareProperties"].get("reality")=="physical"]
print(d[0]["identifier"])' "$J")"; rm -f "$J"
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed. Open LifeWorld Voice on the phone."
