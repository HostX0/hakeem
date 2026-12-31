#!/bin/zsh
# Makes dist/Hakeem-<version>.zip, which opens on any Mac without a warning. It publishes nothing.
# Needs Xcode signed in to a paid developer account, and its team:
#   TEAM_ID=XXXXXXXXXX scripts/release.sh
# Xcode signs with the team's Developer ID and sends the app to Apple, so no password is stored here.
set -euo pipefail
cd "${0:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export VERSION=${VERSION:-0.2.0} UNIVERSAL=1
: ${TEAM_ID:?Set TEAM_ID to your developer team}
APP=dist/Hakeem.app ZIP=dist/Hakeem-$VERSION.zip WORK=$(mktemp -d)
trap 'rm -rf $WORK' EXIT
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first, so the release matches the source."; exit 1; }

swift test
scripts/build-app.sh
if LC_ALL=C grep -rqaF -e "$HOME" -e "/Users/$USER" $APP; then echo "The app contains paths of this Mac."; exit 1; fi

ARCHIVE=$WORK/Hakeem.xcarchive
mkdir -p $ARCHIVE/Products/Applications
ditto $APP $ARCHIVE/Products/Applications/Hakeem.app
python3 - $WORK $VERSION $TEAM_ID <<'P'
import datetime, plistlib, sys
work, version, team = sys.argv[1:]
def write(name, value):
    with open(f"{work}/{name}", "wb") as f: plistlib.dump(value, f)
write("Hakeem.xcarchive/Info.plist", {
    "ArchiveVersion": 2, "CreationDate": datetime.datetime.now(), "Name": "Hakeem", "SchemeName": "Hakeem",
    "ApplicationProperties": {
        "ApplicationPath": "Applications/Hakeem.app", "Architectures": ["arm64", "x86_64"],
        "CFBundleIdentifier": "io.github.hostx0.hakeem", "CFBundleShortVersionString": version,
        "CFBundleVersion": version, "SigningIdentity": "-", "Team": team}})
write("upload.plist", {"method": "developer-id", "destination": "upload", "signingStyle": "automatic", "teamID": team})
P
xcodebuild -exportArchive -archivePath $ARCHIVE -exportPath $WORK/upload -exportOptionsPlist $WORK/upload.plist -allowProvisioningUpdates

# Apple usually answers within a few minutes.
for i in {1..60}; do
  xcodebuild -exportNotarizedApp -archivePath $ARCHIVE -exportPath $WORK/ready >$WORK/wait.log 2>&1 && break
  sleep 20
done
[[ -d $WORK/ready/Hakeem.app ]] || { cat $WORK/wait.log; exit 1; }
rm -rf $APP $ZIP
ditto $WORK/ready/Hakeem.app $APP
xcrun stapler validate $APP
spctl --assess --type execute --verbose $APP
ditto -c -k --keepParent $APP $ZIP
shasum -a 256 $ZIP
