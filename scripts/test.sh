#!/bin/zsh
# Runs the tests with the Command Line Tools alone (no Xcode). Extra arguments go to `swift test`.
set -e
cd "${0:A:h}/.."
D="$(xcode-select -p)/Library/Developer"
exec swift test -Xswiftc -F"$D/Frameworks" -Xlinker -F"$D/Frameworks" \
  -Xlinker -rpath -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
