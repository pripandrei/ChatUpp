#!/bin/zsh
set -e

# defaults: dev scheme, currently booted simulator
SCHEME=ChatUpp-Dev CONFIG=Dev APP=ChatUpp_Dev.app BUNDLE=com.pripandreika.com.ChatUpp.Dev
UDID=$(xcrun simctl list devices booted | grep -Eo '[0-9A-F-]{36}' | head -n1)

while getopts "d:p" o; do
  case $o in
    d) UDID=$OPTARG ;;                                   # -d <simulator or device id>
    p) SCHEME=ChatUpp-Prod CONFIG=Release APP=ChatUpp.app BUNDLE=com.pripandreika.com.ChatUpp ;;  # -p = prod (values to verify)
  esac
done

if xcrun simctl list devices | grep -q "$UDID"; then
  SDK=iphonesimulator DEST="platform=iOS Simulator,id=$UDID"
else
  SDK=iphoneos DEST="platform=iOS,id=$UDID"
fi

xcodebuild -workspace ChatUpp.xcworkspace -scheme $SCHEME -configuration $CONFIG \
  -destination "$DEST" -derivedDataPath build build

APP_PATH=(build/Build/Products/*-$SDK/$APP(om[1]))   # newest match

if [[ $SDK == iphonesimulator ]]; then
  open -a Simulator
  xcrun simctl boot $UDID 2>/dev/null || true
  xcrun simctl bootstatus $UDID -b
  xcrun simctl install $UDID $APP_PATH
  xcrun simctl launch --console --terminate-running-process $UDID $BUNDLE
else
  xcrun devicectl device install app --device $UDID $APP_PATH
  xcrun devicectl device process launch --device $UDID --terminate-existing --console $BUNDLE
fi