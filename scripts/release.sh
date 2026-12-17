#!/bin/bash
# 用 Xcode 里登录的账户做 Developer ID 云签名和 Apple 公证。
set -euo pipefail
cd "$(dirname "$0")/.."
usage() { echo "用法: scripts/release.sh prepare TEAM_ID | submit | finish" >&2; exit 2; }
VERSION=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\).*/\1/p' scripts/build.sh)
[ -n "$VERSION" ] || { echo "读不到 scripts/build.sh 里的版本号" >&2; exit 1; }
ROOT="$PWD/dist/release-$VERSION"
ARCHIVE="$ROOT/FanBar.xcarchive"
REL="Applications/FanBar.app"
case "${1:-}" in
prepare)
    TEAM="${2:-}"
    [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || usage
    [ ! -e "$ROOT" ] || { echo "dist/release-$VERSION 已存在，请先移走，避免覆盖正在公证的版本。" >&2; exit 1; }
    swift test
    scripts/build.sh "$ARCHIVE/Products/Applications"
    /usr/bin/python3 - "$ROOT" "$TEAM" "$(uname -m)" "$REL" <<'PY'
import sys, datetime, pathlib, plistlib
root, (team, cpu, rel) = pathlib.Path(sys.argv[1]), sys.argv[2:]
archive = root / "FanBar.xcarchive"
info = plistlib.loads((archive / "Products" / rel / "Contents/Info.plist").read_bytes())
props = {k: info[k] for k in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString")}
props.update(ApplicationPath=rel, Architectures=[cpu], SigningIdentity="Sign to Run Locally", Team=team)
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
(archive / "Info.plist").write_bytes(plistlib.dumps(dict(
    ArchiveVersion=2, CreationDate=now, Name="FanBar", SchemeName="FanBar", ApplicationProperties=props)))
(root / "upload.plist").write_bytes(plistlib.dumps(dict(
    method="developer-id", destination="upload", teamID=team, signingStyle="automatic",
    manageAppVersionAndBuildNumber=False)))
PY
    echo "归档已准备好，下一步: scripts/release.sh submit"
    ;;
submit)
    [ -f "$ROOT/upload.plist" ] || usage
    [ ! -d "$ARCHIVE/Submissions" ] || { echo "已经提交过，请用 finish 查询结果。" >&2; exit 1; }
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$ROOT/upload.plist" \
        -exportPath "$ROOT/submission" -allowProvisioningUpdates
    ;;
finish)
    cd "$ROOT"
    APP=accepted/FanBar.app
    [ -d "$APP" ] || xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath accepted
    xcrun stapler validate "$APP" || xcrun stapler staple "$APP"
    codesign --verify --strict --deep "$APP"
    syspolicy_check distribution "$APP"
    rm -rf image && mkdir image
    ditto "$APP" image/FanBar.app
    ln -s /Applications image/Applications
    hdiutil create -ov -volname FanBar -srcfolder image -format UDZO -fs HFS+ "FanBar-$VERSION-$(uname -m).dmg"
    shasum -a 256 "FanBar-$VERSION-$(uname -m).dmg"
    ;;
*) usage ;;
esac
