#!/bin/sh
# Runs SpartakusCore tests. Works with the Xcode toolchain or the command line tools.
set -e
cd "$(dirname "$0")/../SpartakusCore"
PLUGINS="${DEVELOPER_DIR:-$(xcode-select -p)}/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
  swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
else
  swift test "$@"
fi
