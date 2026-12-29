#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
out="$base/keyboard-results"
mkdir -p "$out"
exec > >(tee "$out/runner.log") 2>&1
app="$(mktemp -d "$base/keyboard.XXXXXX")/KeyboardProbe.app"
bundle=org.tensorfold.KeyboardProbe
mkdir -p "$app"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
# Compile the production bridge and request decoder into this isolated simulator probe.
probe="$(dirname "$app")/Probe.swift"
{
    sed -n '/^struct NotebookRequest:/,/^}/p' app/TensorFoldQwen4/NotebookFiles.swift
    sed '/^private struct NotebookScanner:/,$d' app/TensorFoldQwen4/NotebookView.swift
    cat tests/KeyboardProbe.swift
} >"$probe"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library \
    -sdk "$sdk" -target "$(uname -m)-apple-ios18.0-simulator" \
    app/TensorFoldQwen4/ChatKeyboardLayout.swift app/TensorFoldQwen4/LocalPythonRunner.swift "$probe" \
    -o "$app/KeyboardProbe"
cat >"$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>KeyboardProbe</string>
<key>CFBundleIdentifier</key><string>org.tensorfold.KeyboardProbe</string>
<key>CFBundleName</key><string>KeyboardProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>18.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
</dict></plist>
PLIST
python3 scripts/pack_python.py "$app/PythonBox.html"
python3 scripts/pack_notebook.py "$app/Notebook.html"
codesign --force --sign - "$app"
device="$(python3 - <<'PY'
import json, subprocess
def listing(kind):
    return json.loads(subprocess.check_output(['xcrun','simctl','list',kind,'-j']))[kind]
phones = [d for d in listing('devicetypes') if d['name'].startswith('iPhone')]
phones.sort(key=lambda d: d['name'] != 'iPhone 17 Pro')
runtimes = [r for r in listing('runtimes') if r['isAvailable'] and r['name'].startswith('iOS ')
            and int(r['version'].split('.')[0]) >= 18]
for runtime in sorted(runtimes, key=lambda r: tuple(map(int,r['version'].split('.'))),reverse=True):
    for phone in phones:
        result = subprocess.run(['xcrun','simctl','create','TensorFold Keyboard Probe',
                                 phone['identifier'],runtime['identifier']],capture_output=True,text=True)
        if result.returncode == 0:
            import sys
            print('KEYBOARD simulator',phone['name'],runtime['name'],file=sys.stderr)
            print(result.stdout.strip())
            raise SystemExit
raise SystemExit('KEYBOARD FAIL no compatible iOS simulator runtime')
PY
)"
old="$(defaults read com.apple.iphonesimulator ConnectHardwareKeyboard 2>/dev/null || true)"
cleanup() {
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
    if [[ -n "$old" ]]; then
        defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool "$old"
    else
        defaults delete com.apple.iphonesimulator ConnectHardwareKeyboard 2>/dev/null || true
    fi
}
trap cleanup EXIT
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl bootstatus "$device" -b
xcrun simctl spawn "$device" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl install "$device" "$app"
docs="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(de)' -AppleLocale de_DE
for stage in single multi dismissed PYTHON NOTEBOOK RESULT; do
    for ((attempt=0;attempt<270;attempt++)); do
        if grep -q "^KEYBOARD $stage " "$docs/probe.log" 2>/dev/null; then break; fi
        sleep 0.5
    done
    if ! grep -q "^KEYBOARD $stage " "$docs/probe.log" 2>/dev/null; then
        echo "KEYBOARD FAIL timeout at $stage"
        cat "$docs/probe.log" 2>/dev/null || true
        xcrun simctl io "$device" screenshot "$out/timeout.png" || true
        exit 1
    fi
    cp "$docs/probe.log" "$out/geometry.log"
    grep "^KEYBOARD $stage " "$out/geometry.log"
    if [[ "$stage" != RESULT && "$stage" != PYTHON ]]; then
        xcrun simctl io "$device" screenshot "$out/$stage.png"
        touch "$docs/$stage.ack"
    fi
done
grep -q '^KEYBOARD RESULT PASS$' "$out/geometry.log"
