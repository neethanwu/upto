#!/bin/bash
# Installs the latest release of upto, or updates to it:
#   curl -fsSL https://raw.githubusercontent.com/neethanwu/upto/main/install.sh | bash
# UPTO_DIR is the folder to install into, /Applications unless set.
set -euo pipefail

fail() { echo "upto: $1" >&2; exit 1; }

# Everything is in a function that is called on the last line, so a download that breaks off
# halfway runs nothing.
main() {
    local dmg_url="https://github.com/neethanwu/upto/releases/latest/download/upto.dmg"
    # Who has to have signed the app. macOS itself doesn't check what curl downloads.
    local signed_by='identifier "com.upto.app" and anchor apple generic and certificate leaf[subject.OU] = "AV25N53237"'
    local folder="${UPTO_DIR:-/Applications}"
    local app="$folder/UpTo.app" new="$folder/.UpTo.new.app"

    [ "$(uname -s)" = Darwin ] || fail "needs macOS"
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "needs macOS 14 or later"
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || fail "releases are for Apple silicon only; build it from source on an Intel Mac"
    [ -d "$folder" ] && [ -w "$folder" ] || fail "can't write to $folder; set UPTO_DIR to another folder"

    # Not local: the trap runs after the function has ended.
    work=$(mktemp -d)
    trap 'hdiutil detach -quiet "$work/dmg" 2>/dev/null || true; rm -rf "$work"' EXIT

    echo "Downloading upto..."
    curl -fsSL --proto '=https' -o "$work/upto.dmg" "$dmg_url" || fail "the download failed"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/dmg" "$work/upto.dmg" || fail "can't open the disk image"
    codesign --verify --deep --strict -R="$signed_by" "$work/dmg/UpTo.app" 2>/dev/null || fail "the app's signature is wrong; nothing was installed"

    # Copied next to the old one first, so that one stays if the copy fails.
    rm -rf "$new"
    ditto "$work/dmg/UpTo.app" "$new"
    pkill -f "^$app/Contents/MacOS/UpTo" || true
    rm -rf "$app"
    mv "$new" "$app"
    open "$app"
    echo "Installed upto $(defaults read "$app/Contents/Info" CFBundleShortVersionString) in $folder. Look for the triangle in the menu bar."
}

main
