#!/bin/bash
# Checks the TLA+ models with TLC. Needs Java 11 or later; downloads TLC once into .build.
# The Broken_ configurations each switch off one safeguard and must fail: that shows the
# model would notice if the safeguard were missing.
set -euo pipefail
cd "$(dirname "$0")"

url=https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
sha=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
work=$(cd .. && pwd)/.build/tlc
jar=$work/tla2tools-1.7.4.jar
java=${JAVA:-java}

if ! "$java" -version >/dev/null 2>&1; then
    echo "TLC needs Java 11 or later, for example: brew install openjdk" >&2
    echo "Then run this again, or point JAVA at the java program." >&2
    exit 2
fi

mkdir -p "$work"
if [ ! -f "$jar" ]; then curl -fsSL --max-time 120 -o "$jar.part" "$url" && mv "$jar.part" "$jar"; fi
if [ "$(shasum -a 256 "$jar" | cut -d' ' -f1)" != "$sha" ]; then
    echo "$jar is not the expected TLC 1.7.4. Delete it and run this again." >&2
    exit 2
fi

check() { # <config> <spec> <pass|fail>
    local log=$work/$1.log states=$work/$1.states code=0 result=error
    rm -rf "$states"
    "$java" -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 3 -metadir "$states" \
        -config "$1.cfg" "$2.tla" >"$log" 2>&1 || code=$?
    rm -rf "$states"
    # 12 and 13 mean a property was violated. Anything else is a mistake in the model itself.
    case $code in 0) result=pass ;; 12 | 13) result=fail ;; esac
    if [ "$result" = "$3" ]; then
        echo "ok       $1 ($([ "$3" = pass ] && echo holds || echo "violated, as it must be"))"
    else
        echo "WRONG    $1: expected $3, got $result (exit $code). See $log"
        return 1
    fi
}

jobs=()
check UsageIndex UsageIndex pass & jobs+=($!)
check RefreshGate RefreshGate pass & jobs+=($!)
for config in Broken_*.cfg; do check "${config%.cfg}" UsageIndex fail & jobs+=($!); done
status=0
for job in "${jobs[@]}"; do wait "$job" || status=1; done
exit $status
