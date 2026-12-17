#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
temp="$(mktemp -d)"
trap 'rm -r "$temp"' EXIT
for language in zh-Hans en; do
    ln -s "$PWD/Running/Resources/$language.lproj" "$temp/$language.lproj"
done
xcrun swiftc -swift-version 5 Running/Utilities/FieldTest{Protocol,IFTTable,Course,SpeechText}.swift \
    tools/FieldVoice/main.swift -o "$temp/catalog"
"$temp/catalog"
