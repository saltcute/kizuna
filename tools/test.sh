#!/bin/sh
# Run the KizunaCore tests. Arguments go to `swift test`, e.g. `tools/test.sh --filter VMC`.
# With only the Command Line Tools (or Xcode before its licence is accepted), swift-testing sits
# outside the default search paths, so point at it.
cd "$(dirname "$0")/../KizunaCore" || exit 1
if xcodebuild -version >/dev/null 2>&1; then
  exec swift test "$@"
fi
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
F=$DEVELOPER_DIR/Library/Developer/Frameworks
L=$DEVELOPER_DIR/Library/Developer/usr/lib
exec swift test --build-system native \
  -Xswiftc -F -Xswiftc "$F" \
  -Xswiftc -plugin-path -Xswiftc "$DEVELOPER_DIR/usr/lib/swift/host/plugins/testing" \
  -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L" "$@"
