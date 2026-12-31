#!/bin/bash
# Regressions that must never ship, checked without granting access to the host.
set -euo pipefail
cd -P -- "$(dirname -- "$0")/.."
fail() { echo "Privacy check failed: $*" >&2; exit 1; }
if grep -nE 'CGEventTap|CGEvent[.]tap|CGEventSource|NSEvent[.]modifierFlags|[.]flagsChanged|AXUIElementCreateSystemWide|NSInputMonitoringUsageDescription|CGRequestListenEventAccess|AXUIElementPostKeyboardEvent|CGEventPost|IOHIDManager|keyState\(' Sources/*.swift Info.plist *.lproj/InfoPlist.strings; then
    fail 'unexpected global input/trust path'
fi
if grep -nE 'URLSession|NWConnection|NWListener|NSURLConnection|WKWebView|CFStreamCreatePairWithSocket|SFSafariViewController' Sources/*.swift; then
    fail 'review newly added network APIs before release'
fi
# Pin all monitor call sites to the specific mouse mask they need.
[[ "$(grep -h 'addGlobalMonitorForEvents' Sources/*.swift | wc -l | tr -d ' ')" == 3 ]] || fail 'unexpected global monitor count'
grep -Fq 'matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]' Sources/PaneFlow.swift || fail 'window drag mask'
grep -Fq 'addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])' Sources/DropNavigator.swift || fail 'drop dismissal mask'
grep -Fq 'addGlobalMonitorForEvents(matching: mouseDownMask)' Sources/TrayShelf.swift || fail 'tray mask'
grep -Fq 'mouseDownMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]' Sources/TrayShelf.swift || fail 'tray events'
grep -Fq 'panel.isKeyWindow, event.window === panel' Sources/DropColumns.swift || fail 'keyboard focus'
grep -Fq 'RegisterEventHotKey(' Sources/ActionShortcut.swift || fail 'hot key registration'
grep -Fq 'UnregisterEventHotKey(' Sources/ActionShortcut.swift || fail 'hot key release'
grep -Fq 'guard WindowScope.includes(id)' Sources/ScopedAccess.swift || fail 'per-app authorization'
if grep -n 'CGPreflightScreenCaptureAccess' Sources/{DockShelf,TraySource}.swift | grep -v 'WindowScope.previewsEnabled'; then
    fail 'capture not gated on opt-in'
fi
echo 'PASS no keyboard monitor, targeted authorization, capture opt-in, direct network checks'
