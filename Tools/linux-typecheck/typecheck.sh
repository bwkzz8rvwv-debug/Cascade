#!/bin/bash
#
# Type-checks the macOS application sources WITHOUT a Mac, against stand-ins for the Apple
# frameworks (stubs/). Needs a Swift 5.9+ toolchain on Linux.
#
#     bash Tools/linux-typecheck/typecheck.sh
#
# What this catches: every mistake inside the application's own code (names, types,
# optionals, access levels, missing cases), in both build shapes: all sources as one
# module (what build.sh does) and CascadeCore as a separate module (what Xcode and
# SwiftPM do).
#
# What it cannot catch: a wrong assumption about an Apple API. The stand-ins declare the
# frameworks the way they are documented, but they are not Apple's SDK. Only a build on
# a Mac is the real check.
#
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
STUBS="$HERE/stubs"
OUT="${TMPDIR:-/tmp}/cascade-typecheck"
rm -rf "$OUT"; mkdir -p "$OUT"

for module in Combine ApplicationServices AppKit Carbon ServiceManagement SwiftUI; do
    if ! swiftc -swift-version 5 -parse-as-library -I "$OUT" -emit-module -module-name "$module" \
        -emit-module-path "$OUT/$module.swiftmodule" "$STUBS/$module"/*.swift 2> "$OUT/$module.log"; then
        echo "The stand-in for $module does not compile:"; grep -A6 ' error: ' "$OUT/$module.log" | head -40
        exit 1
    fi
done

# MenuSupport.swift needs Objective-C selectors, which do not exist on Linux; a stand-in
# with the same shape takes its place.
APP_SOURCES=$(ls "$ROOT"/Sources/Cascade/*.swift | grep -v '/MenuSupport.swift$')
CORE_SOURCES=$(ls "$ROOT"/Sources/CascadeCore/*.swift)
status=0

echo "== one module (as build.sh compiles it) =="
swiftc -swift-version 5 -typecheck -module-name Cascade -I "$OUT" $CORE_SOURCES $APP_SOURCES "$STUBS/Extra/MenuSupportStub.swift" > "$OUT/single.log" 2>&1 || status=1
grep -A7 -E ' (error|warning): ' "$OUT/single.log" | head -150
echo "$(grep -c ' error: ' "$OUT/single.log") error(s), $(grep -c ' warning: ' "$OUT/single.log") warning(s)"

echo "== two modules (as Xcode and SwiftPM compile it) =="
swiftc -swift-version 5 -parse-as-library -emit-module -module-name CascadeCore \
    -emit-module-path "$OUT/CascadeCore.swiftmodule" $CORE_SOURCES > "$OUT/core.log" 2>&1 || status=1
grep -A7 -E ' (error|warning): ' "$OUT/core.log" | head -60
swiftc -swift-version 5 -typecheck -module-name Cascade -I "$OUT" $APP_SOURCES "$STUBS/Extra/MenuSupportStub.swift" > "$OUT/double.log" 2>&1 || status=1
grep -A7 -E ' (error|warning): ' "$OUT/double.log" | head -150
echo "$(grep -c ' error: ' "$OUT/double.log") error(s), $(grep -c ' warning: ' "$OUT/double.log") warning(s)"
exit $status
