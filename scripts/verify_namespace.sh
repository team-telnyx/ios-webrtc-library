#!/bin/sh

## Verifies that a built WebRTC xcframework is fully namespaced, so it cannot clash with
## another WebRTC build (stasel/WebRTC, Google's, or one inside another vendor SDK).
##
## Checks every slice for:
##   - framework folder, binary, CFBundleExecutable and module map all named ${FRAMEWORK_NAME}
##   - CFBundleIdentifier == ${BUNDLE_ID}
##   - headers import <${FRAMEWORK_NAME}/...> and never <WebRTC/...>
##   - every Objective-C class and protocol defined in the binary starts with ${OBJC_PREFIX}
##     (the Objective-C runtime keeps one class per name per process, unlike C/C++ symbols)
##   - every category on an Apple class (NSString, UIDevice, ...) has a ${OBJC_PREFIX} name and
##     only ${OBJC_PREFIX}-lowercase_ methods (they are merged into the shared Apple class)
##   - a Swift app compiles and links against the framework
##
## Usage: sh scripts/verify_namespace.sh <path/to/TelnyxWebRTC.xcframework>
## Exits non-zero if any check fails.

XCFRAMEWORK="$1"
FRAMEWORK_NAME="${FRAMEWORK_NAME:-TelnyxWebRTC}"
BUNDLE_ID="${BUNDLE_ID:-com.telnyx.webrtc.lib}"
OBJC_PREFIX="${OBJC_PREFIX:-TNX}"
PLISTBUDDY_EXEC="/usr/libexec/PlistBuddy"

if [ -z "$XCFRAMEWORK" ] || [ ! -d "$XCFRAMEWORK" ]; then
    echo "Usage: sh scripts/verify_namespace.sh <path/to/${FRAMEWORK_NAME}.xcframework>"
    exit 1
fi

FAILURES=0
fail() { echo "  ❌ $1"; FAILURES=$((FAILURES+1)); }
ok() { echo "  ✅ $1"; }

# Prints the names in the given objc metadata section of an `otool -ov` dump.
# Class names come from the class_ro_t `name` field (8-space indent), which is present
# even for internal classes whose symbols were stripped.
objc_names() {
    local dump="$1"
    local section="$2"
    local indent="$3"
    awk -v section="$section" -v indent="$indent" '
        /^Contents of \(__DATA[^,]*,/ { inside = ($0 ~ "," section "\\)") ; next }
        inside {
            if (match($0, "^" indent "name +0x[0-9a-f]+ ")) { print substr($0, RLENGTH + 1) }
        }' "$dump" | sort -u
}

for SLICE in "$XCFRAMEWORK"/*/; do
    SLICE_NAME="$(basename "$SLICE")"
    FW="${SLICE}${FRAMEWORK_NAME}.framework"
    echo "▶︎ ${SLICE_NAME}"

    if [ ! -d "$FW" ]; then
        fail "missing ${FRAMEWORK_NAME}.framework (found: $(ls "$SLICE" | tr '\n' ' '))"
        continue
    fi

    # macOS / Catalyst frameworks are versioned bundles.
    if [ -d "$FW/Versions/A" ]; then
        CONTENTS="$FW/Versions/A"; PLIST="$CONTENTS/Resources/Info.plist"
    else
        CONTENTS="$FW"; PLIST="$FW/Info.plist"
    fi
    BINARY="$CONTENTS/$FRAMEWORK_NAME"

    [ -f "$BINARY" ] && ok "binary ${FRAMEWORK_NAME}" || fail "binary ${FRAMEWORK_NAME} not found"

    EXECUTABLE="$("$PLISTBUDDY_EXEC" -c "Print :CFBundleExecutable" "$PLIST" 2>/dev/null)"
    IDENTIFIER="$("$PLISTBUDDY_EXEC" -c "Print :CFBundleIdentifier" "$PLIST" 2>/dev/null)"
    [ "$EXECUTABLE" = "$FRAMEWORK_NAME" ] && ok "CFBundleExecutable ${EXECUTABLE}" || fail "CFBundleExecutable is '${EXECUTABLE}', expected ${FRAMEWORK_NAME}"
    [ "$IDENTIFIER" = "$BUNDLE_ID" ] && ok "CFBundleIdentifier ${IDENTIFIER}" || fail "CFBundleIdentifier is '${IDENTIFIER}', expected ${BUNDLE_ID}"

    if grep -q "framework module ${FRAMEWORK_NAME} " "$CONTENTS/Modules/module.modulemap" 2>/dev/null; then
        ok "module map declares module ${FRAMEWORK_NAME}"
    else
        fail "module map does not declare 'framework module ${FRAMEWORK_NAME}'"
    fi

    if [ "$FRAMEWORK_NAME" != "WebRTC" ]; then
        STALE_IMPORTS="$(grep -rl "<WebRTC/" "$CONTENTS/Headers" 2>/dev/null | wc -l | tr -d ' ')"
        [ "$STALE_IMPORTS" = "0" ] && ok "headers import <${FRAMEWORK_NAME}/...>" || fail "${STALE_IMPORTS} header(s) still import <WebRTC/...>"
    fi

    [ -f "$BINARY" ] || continue

    # Check one architecture per slice; all architectures are built from the same sources.
    ARCH="$(lipo -archs "$BINARY" | awk '{print $1}')"
    DUMP="$(mktemp)"
    xcrun otool -arch "$ARCH" -ov "$BINARY" > "$DUMP"

    CLASSES="$(objc_names "$DUMP" __objc_classlist '        ')"
    PROTOCOLS="$(objc_names "$DUMP" __objc_protolist '    ')"
    CLASS_COUNT="$(printf '%s\n' "$CLASSES" | grep -c .)"
    BAD_CLASSES="$(printf '%s\n' "$CLASSES" | grep . | grep -v "^${OBJC_PREFIX}")"
    # Protocols adopted from Apple frameworks are listed too; only WebRTC's own must be prefixed.
    BAD_PROTOCOLS="$(printf '%s\n' "$PROTOCOLS" | grep . | grep -vE '^(NS|UI|AV|CA|CB|MTK|GLK)' | grep -v "^${OBJC_PREFIX}")"

    if [ "$CLASS_COUNT" -eq 0 ]; then
        fail "no Objective-C classes found in ${ARCH} binary (otool output format changed?)"
    elif [ -z "$BAD_CLASSES" ]; then
        ok "all ${CLASS_COUNT} Objective-C classes start with ${OBJC_PREFIX}"
    else
        fail "Objective-C classes without ${OBJC_PREFIX} prefix: $(echo $BAD_CLASSES)"
    fi
    [ -z "$BAD_PROTOCOLS" ] && ok "WebRTC protocols start with ${OBJC_PREFIX}" || fail "protocols without ${OBJC_PREFIX} prefix: $(echo $BAD_PROTOCOLS)"

    # Category methods on Apple classes: they are merged into the shared Apple class, so
    # every method (and property) name must carry the lowercase prefix, e.g. tnx_stdString.
    # Layout per category: "    name <category>", "    cls <class>", then method/property
    # entries as "        name 0x... <selector>".
    SELECTOR_PREFIX="$(echo "$OBJC_PREFIX" | tr '[:upper:]' '[:lower:]')_"
    CATEGORY_METHODS="$(awk '
        /^Contents of \(__DATA[^,]*,/ { inside = ($0 ~ ",__objc_catlist\\)"); next }
        inside && /^    name / { cat = $3; cls = "" }
        inside && /^    cls /  { cls = $3; sub(/^_OBJC_CLASS_\$_/, "", cls) }
        inside && /^        name +0x[0-9a-f]+ / && cls ~ /^(NS|UI|AV|CA|CB|CM|MTK|GLK)/ { print cls "(" cat ") " $3 }
    ' "$DUMP" | sort -u)"
    CATEGORY_COUNT="$(printf '%s\n' "$CATEGORY_METHODS" | grep -c .)"
    BAD_CATEGORY_METHODS="$(printf '%s\n' "$CATEGORY_METHODS" | grep . | awk -v p="$SELECTOR_PREFIX" 'index($2, p) != 1 { print $1 " " $2 }')"
    if [ -z "$BAD_CATEGORY_METHODS" ]; then
        ok "all ${CATEGORY_COUNT} category methods on Apple classes start with ${SELECTOR_PREFIX}"
    else
        fail "category methods on Apple classes without ${SELECTOR_PREFIX} prefix: $(echo $BAD_CATEGORY_METHODS)"
    fi
    # Category names: a duplicate one makes clang warn when both WebRTC modules are imported.
    CATEGORY_NAMES="$(printf '%s\n' "$CATEGORY_METHODS" | grep . | awk '{ print $1 }' | sort -u)"
    BAD_CATEGORY_NAMES="$(printf '%s\n' "$CATEGORY_NAMES" | grep . | grep -v "(${OBJC_PREFIX}")"
    if [ -z "$BAD_CATEGORY_NAMES" ]; then
        ok "all $(printf '%s\n' "$CATEGORY_NAMES" | grep -c .) category names on Apple classes start with ${OBJC_PREFIX}"
    else
        fail "category names on Apple classes without ${OBJC_PREFIX} prefix: $(echo $BAD_CATEGORY_NAMES)"
    fi
    rm -f "$DUMP"
done

# Consumer test: compile and link a Swift file against the iOS simulator slice exactly as an
# app would. Catches headers and binary disagreeing on names (e.g. headers declaring
# RTCPeerConnectionFactory while the binary exports TNXRTCPeerConnectionFactory), which the
# binary inspection above cannot see.
SIM_SLICE="$(ls -d "$XCFRAMEWORK"/ios-*-simulator 2>/dev/null | head -1)"
if [ -n "$SIM_SLICE" ]; then
    echo "▶︎ consumer compile + link test ($(basename "$SIM_SLICE"))"
    TEST_DIR="$(mktemp -d)"
    cat > "$TEST_DIR/main.swift" <<EOF
import ${FRAMEWORK_NAME}

RTCInitializeSSL()
let factory = ${OBJC_PREFIX}RTCPeerConnectionFactory()
let configuration = ${OBJC_PREFIX}RTCConfiguration()
let constraints = ${OBJC_PREFIX}RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
let session = ${OBJC_PREFIX}RTCAudioSession.sharedInstance()
let offer = ${OBJC_PREFIX}RTCSessionDescription(type: RTCSdpType.offer, sdp: "")
print(factory, configuration, constraints, session, offer, kRTCMediaStreamTrackKindAudio)
EOF
    SIM_ARCH="$(uname -m)"
    if xcrun -sdk iphonesimulator swiftc -target "${SIM_ARCH}-apple-ios13.0-simulator" \
        -F "$SIM_SLICE" -framework "$FRAMEWORK_NAME" \
        -o "$TEST_DIR/consumer" "$TEST_DIR/main.swift" > "$TEST_DIR/log.txt" 2>&1; then
        ok "Swift app imports ${FRAMEWORK_NAME} and links ${OBJC_PREFIX}RTC* types"
    else
        fail "Swift consumer test failed to compile/link:"
        sed 's/^/      /' "$TEST_DIR/log.txt" | head -20
    fi
    rm -rf "$TEST_DIR"
fi

echo
if [ "$FAILURES" -eq 0 ]; then
    echo "✅ ${FRAMEWORK_NAME} namespace verified"
else
    echo "❌ ${FAILURES} namespace check(s) failed"
    exit 1
fi
