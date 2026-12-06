#!/bin/sh
# Run from the repository root. Pass the UDID of a booted iOS simulator.
set -eu
device=${1:?Pass a booted simulator UDID}
work=$(mktemp -d)
assets=router/models/SimulatorRouter
app_id=dev.adaptiveai.demo
xcrun coremlcompiler compile "$assets/Router.mlpackage" "$assets"
xcodebuild -quiet -project apps/ios/AdaptiveAIDemo.xcodeproj -scheme AdaptiveAIDemo \
  -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -derivedDataPath "$work" build
products="$work/Build/Products/Debug-iphonesimulator"
xcrun simctl install "$device" "$products/AdaptiveAIDemo.app"
container=$(xcrun simctl get_app_container "$device" "$app_id" data)
target="$container/Documents/SimulatorRouter"
mkdir -p "$target"
cp -R "$assets/Router.mlmodelc" "$assets/merges.bin" "$assets/framing.json" "$target/"
xcrun simctl launch --terminate-running-process "$device" "$app_id"
xcrun --sdk iphonesimulator swiftc -O -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -target arm64-apple-ios17.0-simulator -I "$products" "$products"/*.o \
  apps/ios/AdaptiveAIDemo/SimulatorRouter.swift router/simulator-check/main.swift -o "$work/parity"
router/.venv/bin/python router/simulator-check/reference.py
cp router/models/simulator-reference.json "$work/reference.json"
xcrun simctl spawn "$device" "$work/parity" "$target" "$work/reference.json"
