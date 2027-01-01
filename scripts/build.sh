#!/bin/zsh
# Builds and signs the program into dist/. No administrator rights are needed; installing is a separate step (see the README).
set -e
cd "${0:A:h}/.."
swift build -c release --product agent-keyring
mkdir -p dist
cp -f .build/release/agent-keyring dist/agent-keyring
# Ad-hoc signature with the hardened runtime and no entitlements, so that no debugger can attach.
codesign --force --sign - --options runtime --identifier local.agent-keyring dist/agent-keyring
codesign --verify --strict dist/agent-keyring
if codesign -d --entitlements - dist/agent-keyring 2>/dev/null | grep -q get-task-allow; then echo "ERROR: debugging is allowed"; exit 1; fi
codesign -d -v dist/agent-keyring 2>&1 | grep -q 'flags=.*runtime' || { echo "ERROR: no hardened runtime"; exit 1; }
echo "Built and signed: $PWD/dist/agent-keyring"
shasum -a 256 dist/agent-keyring
