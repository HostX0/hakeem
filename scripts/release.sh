#!/bin/zsh
# Makes dist/Hakeem-<version>.zip, which opens on any Mac without a warning. It publishes nothing.
# Needs, once per Mac:
#   - a "Developer ID Application" certificate in the keychain
#   - xcrun notarytool store-credentials hakeem-notary
set -euo pipefail
cd "${0:h}/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export VERSION=${VERSION:-0.2.0} UNIVERSAL=1
PROFILE=${PROFILE:-hakeem-notary}
APP=dist/Hakeem.app ZIP=dist/Hakeem-$VERSION.zip

SIGN_ID=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
[[ -n $SIGN_ID ]] || { echo "No Developer ID Application certificate in the keychain."; exit 1; }
xcrun notarytool history --keychain-profile $PROFILE >/dev/null 2>&1 || { echo "No working notary credentials named $PROFILE."; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first, so the release matches the source."; exit 1; }

swift test
export SIGN_ID
scripts/build-app.sh
rm -f $ZIP
ditto -c -k --keepParent $APP $ZIP
xcrun notarytool submit $ZIP --keychain-profile $PROFILE --wait --timeout 30m
xcrun stapler staple $APP          # fails when Apple did not accept the app
rm -f $ZIP
ditto -c -k --keepParent $APP $ZIP
spctl --assess --type execute --verbose $APP
shasum -a 256 $ZIP
