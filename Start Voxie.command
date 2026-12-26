#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ -d "$HOME/Applications/Voxie.app" ]]; then
    open "$HOME/Applications/Voxie.app"
    exit
fi
build="$HOME/Library/Developer/Xcode/DerivedData/VoxieLocal"
xcodebuild -quiet -scheme Voxie -configuration Debug -destination 'platform=macOS' -derivedDataPath "$build" build
open "$build/Build/Products/Debug/Voxie.app"
