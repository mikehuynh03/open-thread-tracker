#!/bin/bash
# Builds "build/Open Thread Tracker.app" and signs it.
# With --install it also goes to ~/Applications and is started there, in place of every copy that runs.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 || $* == --install ]] || { echo "usage: $0 [--install]" >&2; exit 2; }

app="build/Open Thread Tracker.app"
swift build -c release --product TrackerApp

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/TrackerApp" "$app/Contents/MacOS/TrackerApp"
cp -R Sources/TrackerApp/Web "$app/Contents/Resources/Web"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.mikehuynh03.open-thread-tracker</string>
    <key>CFBundleName</key><string>Open Thread Tracker</string>
    <key>CFBundleExecutable</key><string>TrackerApp</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ && !found { print $2; found=1 }') || identity=
codesign --force --sign "${identity:--}" "$app"
echo "Built $app"
[[ $# == 1 ]] || exit 0

folder="${INSTALL_FOLDER:-$HOME/Applications}"
target="$folder/Open Thread Tracker.app"
new="$folder/.open-thread-tracker-new"
old="$folder/.open-thread-tracker-old"
copies() { ps -xo pid=,comm= | awk '/\/Open Thread Tracker\.app\/Contents\/MacOS\/TrackerApp$/ { print $1 }'; }
runs() { [[ $(ps -xo comm=) == *"$1/Contents/MacOS/TrackerApp"* ]]; }
start() {
  # Again and again: macOS can refuse just after the old copy ended.
  for _ in {1..20}; do
    open -g "$1" || true
    sleep 0.5
    if runs "$1"; then return 0; fi
  done
  return 1
}
end() {
  [[ -n $(copies) ]] || return 0
  kill $(copies) 2>/dev/null || true
  for _ in {1..50}; do [[ -n $(copies) ]] || return 0; sleep 0.1; done
  kill -9 $(copies) 2>/dev/null || true
  sleep 0.5
}

mkdir -p "$folder"
rm -rf "$new"
cp -R "$app" "$new"
codesign --verify --strict "$new"

# Whatever stops this half-way, the app he had is back in its place.
trap '[[ -e $target || ! -e $old ]] || mv "$old" "$target"' EXIT
if [[ -e $target ]]; then
  rm -rf "$old"
  mv "$target" "$old"
fi
mv "$new" "$target"

was=$(ps -o comm= -p "$(copies | head -1)" 2>/dev/null) || true
end
if start "$target" && sleep 2 && runs "$target"; then
  rm -rf "$old"
  echo "Installed and started $target"
  bash scripts/setup.sh
  exit 0
fi

echo "The new copy did not keep running. Going back to the one before." >&2
end
rm -rf "$target"
[[ ! -e $old ]] || mv "$old" "$target"
[[ -z $was ]] || start "${was%/Contents/MacOS/*}"
exit 1
