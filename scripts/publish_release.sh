#!/bin/sh

## Publishes a locally built TelnyxWebRTC.xcframework as a GitHub release (manual alternative
## to the "TelnyxWebRTC Release" workflow).
##
##  1. Points Package.swift, Telnyx-WebRTC-lib.podspec and README.md at the release,
##     with the zip's SHA-256 checksum.
##  2. Commits those files and pushes the current branch.
##  3. Creates a DRAFT release <version> on team-telnyx/ios-webrtc-library, targeting that
##     commit, with the xcframework zip and dSYM zip from out/ (via the `gh` CLI).
##
## Then: review the draft release and publish it. Publishing creates the <version> tag on the
## commit from step 2, so SPM resolves the Package.swift with the right URL and checksum.
##
## Usage (from the repository root, after scripts/build.sh):
##   sh scripts/publish_release.sh <milestone> [version] [--dry-run]
##   sh scripts/publish_release.sh 150              # release 150.0.0
##   sh scripts/publish_release.sh 150 150.0.1      # rebuild of M150
##   --dry-run: only update the files locally, do not create a release. Use it to put the
##              checksum in a PR; after merging, run again without --dry-run on main.

set -e

FRAMEWORK_NAME="${FRAMEWORK_NAME:-TelnyxWebRTC}"
REPO="${REPO:-team-telnyx/ios-webrtc-library}"
PODSPEC="Telnyx-WebRTC-lib.podspec"
OUTPUT_DIR="out"

DRY_RUN=false
ARGS=""
for arg in "$@"; do
    if [ "$arg" = "--dry-run" ]; then DRY_RUN=true; else ARGS="$ARGS $arg"; fi
done
# shellcheck disable=SC2086
set -- $ARGS

MILESTONE="$1"
VERSION="${2:-${MILESTONE}.0.0}"

case "$MILESTONE" in
    ''|*[!0-9]*) echo "Usage: sh scripts/publish_release.sh <milestone> [version] [--dry-run]"; exit 1 ;;
esac
if ! echo "$VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "❌ Version must look like ${MILESTONE}.0.0, got: $VERSION"; exit 1
fi

METADATA="${OUTPUT_DIR}/metadata.json"
if [ ! -f "$METADATA" ]; then
    echo "❌ ${METADATA} not found. Run scripts/build.sh first."; exit 1
fi
ZIP="${OUTPUT_DIR}/$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["file"])' "$METADATA")"
DSYM="${OUTPUT_DIR}/$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["dsym"])' "$METADATA")"
BRANCH="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["branch"])' "$METADATA")"
COMMIT="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"])' "$METADATA")"
CHECKSUM="$(shasum -a 256 "$ZIP" | awk '{ print $1 }')"

ASSET="${FRAMEWORK_NAME}-M${MILESTONE}.xcframework.zip"
DSYM_ASSET="${FRAMEWORK_NAME}-M${MILESTONE}-dSYM.zip"

echo "Release:   ${VERSION} (WebRTC M${MILESTONE}, ${BRANCH} @ ${COMMIT})"
echo "Framework: ${ZIP}"
echo "Checksum:  ${CHECKSUM}"

# Refuse to publish a build that is not fully namespaced.
rm -rf "${OUTPUT_DIR}/.verify" && mkdir -p "${OUTPUT_DIR}/.verify"
unzip -q "$ZIP" -d "${OUTPUT_DIR}/.verify"
sh scripts/verify_namespace.sh "${OUTPUT_DIR}/.verify/${FRAMEWORK_NAME}.xcframework" > "${OUTPUT_DIR}/.verify/result.txt" \
    || { cat "${OUTPUT_DIR}/.verify/result.txt"; exit 1; }
tail -1 "${OUTPUT_DIR}/.verify/result.txt"
rm -rf "${OUTPUT_DIR}/.verify"

if [ "$DRY_RUN" = false ]; then
    if gh release view "$VERSION" --repo "$REPO" > /dev/null 2>&1; then
        echo "❌ Release ${VERSION} already exists on ${REPO}. Use a new patch version, e.g. ${MILESTONE}.0.1"; exit 1
    fi
fi

# Point the package files at the release.
URL_PATTERN="[0-9]+\.[0-9]+\.[0-9]+/${FRAMEWORK_NAME}-M[0-9]+\.xcframework\.zip"
ASSET_PATH="${VERSION}/${ASSET}"
sed -i '' -E \
    -e "s#${URL_PATTERN}#${ASSET_PATH}#" \
    -e "s#checksum: \"[0-9a-f]+\"#checksum: \"${CHECKSUM}\"#" \
    Package.swift
sed -i '' -E \
    -e "s#${URL_PATTERN}#${ASSET_PATH}#" \
    -e "s#spec\.version( +)= \"[0-9]+\.[0-9]+\.[0-9]+\"#spec.version\1= \"${VERSION}\"#" \
    "$PODSPEC"
sed -i '' -E \
    -e "s#\.upToNextMajor\(from: \"[0-9]+\.[0-9]+\.[0-9]+\"\)#.upToNextMajor(from: \"${VERSION}\")#" \
    -e "s#pod 'Telnyx-WebRTC-lib', '~> [0-9]+\.[0-9]+\.[0-9]+'#pod 'Telnyx-WebRTC-lib', '~> ${VERSION}'#" \
    README.md

echo
git --no-pager diff --stat -- Package.swift "$PODSPEC" README.md
echo
if [ "$DRY_RUN" = true ]; then
    echo "✅ Dry run: files updated, no release created."
    exit 0
fi

# The release tag must point at a commit whose Package.swift has this checksum.
# Files already up to date (e.g. updated with --dry-run in a merged PR): nothing to commit.
if ! git diff --quiet HEAD -- Package.swift "$PODSPEC" README.md; then
    git add Package.swift "$PODSPEC" README.md
    git commit -m "Release ${VERSION} (WebRTC M${MILESTONE})" -- Package.swift "$PODSPEC" README.md
fi
git push origin HEAD
TARGET="$(git rev-parse HEAD)"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "⚠️  Uncommitted changes besides the release files are not part of release ${VERSION}."
fi

STAGING="$(mktemp -d)"
cp "$ZIP" "${STAGING}/${ASSET}"
cp "$DSYM" "${STAGING}/${DSYM_ASSET}"
NOTES="${FRAMEWORK_NAME} built from Google WebRTC M${MILESTONE}.

Release notes: https://webrtc.googlesource.com/src.git/+log/refs/${BRANCH}/
WebRTC Branch: [${BRANCH}](https://chromium.googlesource.com/external/webrtc/+log/${BRANCH})
WebRTC Commit: \`${COMMIT}\`
SHA 256 checksum: \`${CHECKSUM}\`"
gh release create "$VERSION" --repo "$REPO" --draft --target "$TARGET" --title "M${MILESTONE}" --notes "$NOTES" \
    "${STAGING}/${ASSET}" "${STAGING}/${DSYM_ASSET}"
rm -rf "$STAGING"

echo "✅ Draft release created for ${TARGET}: https://github.com/${REPO}/releases/tag/${VERSION}"
echo "Next: review the draft and publish it (gh release edit ${VERSION} --repo ${REPO} --draft=false)."
