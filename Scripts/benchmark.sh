#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
src="${SOURCE_ROOT:-$PWD/..}"
cache="${CATALOG:-$HOME/Library/Caches/SkyAbove/active.csv.lz4}"
if [[ -z ${CATALOG:-} && ! -s "$cache" ]]; then cache="${cache%.lz4}"; fi
if [[ ! -s "$cache" ]]; then
    echo "Set CATALOG to a current CelesTrak active CSV or SkyAbove .lz4 cache." >&2
    exit 1
fi
if [[ ! ${1:-60} =~ ^[1-9][0-9]*$ || ! ${2:-3} =~ ^[1-9][0-9]*$ ]]; then
    echo "Expected positive integers for seconds and rounds." >&2
    exit 1
fi
temp="$(mktemp -d "${TMPDIR:-/tmp}/SkyAboveBench.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
cp -R "$src"/{Sources,Tests,Package.swift,Package.resolved} "$temp/"
cp Benchmark/Run.swift "$temp/Sources/SkyAbove/App/SkyAbove.swift"
fixture="$temp/catalog.csv"
if [[ "$cache" = *.lz4 ]]; then fixture="$fixture.lz4"; fi
cp "$cache" "$fixture"
cd "$temp"
flags=()
if grep -q 'func setCovered(' Sources/SkyAbove/Wallpaper/Desktop.swift; then
    flags=(-Xswiftc -DHAS_COVERAGE)
fi
swift build -c release ${flags[@]+"${flags[@]}"} >&2
"$(swift build -c release --show-bin-path)/SkyAbove" "${1:-60}" "${2:-3}" "$fixture"
