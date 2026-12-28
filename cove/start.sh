#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# start.sh <directory> <sha256 of its SHA256SUMS>: starts the finished programs that this machine can run. THIS RUNS UPSTREAM'S CODE.
# So it has a job of its own, which hands nothing on: check.sh only looks at the files, and a program can look right and not start.
#  - each says the version that its archive has in its name, and so does the VM's half for this machine;
#  - the program keeps two folders the same: a file made afterwards arrives too.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
if [ $# != 2 ] || [ ! -f "$1/SHA256SUMS" ]; then die "usage: start.sh <directory> <sha256 of its SHA256SUMS>"; fi
files=$(cd "$1" && pwd)
[ "$(sha256 "$files/SHA256SUMS")" = "$2" ] || die "these are not the files that were built"
t=$(mktemp -d /tmp/start.XXXXXX) || exit 1 # short: the daemon's socket is in there
trap 'rm -rf "$t"' EXIT

half=''
case "$(uname -s) $(uname -m)" in
"Linux x86_64") targets=x86_64-unknown-linux-musl half=linux_amd64 ;;
"Linux aarch64") targets=aarch64-unknown-linux-musl half=linux_arm64 ;;
"Darwin arm64") targets=aarch64-apple-darwin; if arch -x86_64 /usr/bin/true 2>/dev/null; then targets+=" x86_64-apple-darwin"; else echo "NOT STARTED: the program for x86_64-apple-darwin, because this Mac cannot run it"; fi ;;
"Darwin x86_64") targets=x86_64-apple-darwin ;;
*) die "nothing is built for this machine" ;;
esac

says_version() { # <program> <version> <what>
    local said
    said=$("$1" version 2>&1) || die "$3 does not start: $(head -c 300 <<<"$said" | head -n 1)"
    [ "$said" = "$2" ] || die "$3 does not say it is $2"
    echo "ok: $3 starts, and is $2"
}

arrives() { # <file>
    local n
    for ((n = 0; n < 60; n++)); do [ ! -f "$1" ] || return 0; sleep 1; done
    return 1
}

keeps_the_same() ( # <program> <directory>
    mkdir -p "$2/data" "$2/a" "$2/b"; export MUTAGEN_DATA_DIRECTORY=$2/data
    trap '"$1" daemon stop >/dev/null 2>&1 || true' EXIT
    echo before >"$2/a/before"
    "$1" daemon start && "$1" sync create --no-global-configuration "$2/a" "$2/b" && arrives "$2/b/before" || exit 1
    echo after >"$2/b/after"; arrives "$2/a/after"
)

for target in $targets; do
    archive=$(echo "$files"/cove-folder-*-"$target.tar.gz")
    [ -f "$archive" ] || die "there is no archive for $target"
    grep -qxF "$(sha256 "$archive")  $(basename "$archive")" "$files/SHA256SUMS" || die "$(basename "$archive") is not what was built"
    version=$(basename "$archive" "-$target.tar.gz"); version=${version#cove-folder-}
    mkdir -p "$t/$target/half"; tar -xzf "$archive" -C "$t/$target"; tar -xzf "$t/$target/mutagen-agents.tar.gz" -C "$t/$target/half"
    says_version "$t/$target/mutagen" "$version" "the program for $target"
    [ -z "$half" ] || says_version "$t/$target/half/$half" "$version" "the VM's half for $half"
    keeps_the_same "$t/$target/mutagen" "$t/$target" >"$t/said" 2>&1 || die "the program for $target does not keep two folders the same: $(tail -n 3 "$t/said" | head -c 300)"
    echo "ok: the program for $target keeps two folders the same"
done
