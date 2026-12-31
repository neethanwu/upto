#!/bin/bash
# Installs the latest release of upto, or updates to it:
#   curl -fsSL https://raw.githubusercontent.com/neethanwu/upto/main/install.sh | bash
# UPTO_DIR is the folder to install into, /Applications unless set.
# Releases carry this script with them and run it when their update line is clicked.
set -euo pipefail

fail() { echo "upto: $1" >&2; exit 1; }

# Everything is in a function that is called on the last line, so a download that breaks off
# halfway runs nothing.
main() {
    local dmg_url="https://github.com/neethanwu/upto/releases/latest/download/upto.dmg"
    # Who has to have signed the app. macOS itself doesn't check what curl downloads.
    local signed_by='identifier "com.upto.app" and anchor apple generic and certificate leaf[subject.OU] = "AV25N53237"'
    local folder="${UPTO_DIR:-/Applications}"
    local app="$folder/UpTo.app" new="$folder/.UpTo.new.app" old="$folder/.UpTo.old.app"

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

    # The old one stays, and keeps running, until the new one is in its place.
    rm -rf "$new" "$old"
    ditto "$work/dmg/UpTo.app" "$new"
    if [ -e "$app" ]; then mv "$app" "$old" || fail "can't replace $app"; fi
    if ! mv "$new" "$app"; then
        [ ! -e "$old" ] || mv "$old" "$app"
        fail "can't write to $app"
    fi

    # While the old one still runs, macOS would bring that to the front instead of starting this one.
    # -a, as it may be the old one that runs this script.
    pkill -af "^$app/Contents/MacOS/UpTo" || true
    for _ in {1..50}; do
        pgrep -aqf "^$app/Contents/MacOS/UpTo" || break
        sleep 0.1
    done
    rm -rf "$old"
    open "$app"
    echo "Installed upto $(defaults read "$app/Contents/Info" CFBundleShortVersionString) in $folder. Look for the triangle in the menu bar."
}

main
