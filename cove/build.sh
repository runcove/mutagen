#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# build.sh mac  <upstream commit> <new directory> [<version>]            on a Mac: the two Mac programs
# build.sh pack <upstream commit> <new directory> [<version>] [mac=<directory>]   on Linux: every other program, the archives, SHA256SUMS
# This compiles upstream's code and never runs it. The same commit gives the same bytes.
# An archive holds: mutagen, mutagen-agents.tar.gz (the VM's half, Linux on both CPUs), THIRD-PARTY-NOTICES.
#
# Why a Mac: Mutagen watches a folder there through FSEvents, which needs C code (pkg/filesystem/watching,
# watch_recursive_darwin_cgo.go). Built without it, Mutagen asks for every file again and again instead.
# Upstream's scripts/build.go builds its Mac programs on a Mac for the same reason, with the settings used here
# except for the oldest macOS: it names 12, and the Go in pin needs 13.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
usage() { die "usage: build.sh mac|pack <commit> <new directory> [<version>] [mac=<directory>]"; }
if [ $# -lt 3 ] || [ -e "$3" ]; then usage; fi
what=$1 commit=$2; mkdir -p "$3"; out=$(cd "$3" && pwd); shift 3
release='' macs=''
for a in "$@"; do case $a in mac=*) macs=$(cd "${a#mac=}" && pwd) ;; *) release=$a ;; esac; done
version=$("$here/source.sh" "$commit" "$out/src" ${release:+"$release"})
go_settings
"$here/sums.sh" "$out/src" >&2
cd "$out/src"

# Upstream's scripts/build.go names a tag for each program. Without it one builds, and ends as soon as it is started.
compile() { # <package> <to> <os> <cpu>
    local tag
    case $1 in mutagen) tag=mutagencli ;; mutagen-agent) tag=mutagenagent ;; *) die "no tag is known for $1" ;; esac
    GOOS=$3 GOARCH=$4 go build -tags "$tag" -trimpath -buildvcs=false -ldflags='-s -w' -o "$2" "./cmd/$1"
}

sums() { # the files named here, in this order, in the current directory
    for f in "$@"; do echo "$(sha256 "$f")  $f"; done
}

case $what in
mac)
    [ "$(uname -s)" = Darwin ] || die "the Mac programs are built on a Mac"
    export CGO_ENABLED=1 CGO_CFLAGS=-mmacosx-version-min=13 CGO_LDFLAGS=-mmacosx-version-min=13 # the oldest that the Go in pin runs on
    mkdir "$out/files"
    for cpu in amd64 arm64; do compile mutagen "$out/files/darwin_$cpu" darwin $cpu; done
    cd "$out/files"; sums darwin_amd64 darwin_arm64 >"$out/files/SHA256SUMS"
    ;;
pack)
    export CGO_ENABLED=0
    mkdir "$out/agents" "$out/programs" "$out/files"
    for cpu in amd64 arm64; do
        compile mutagen-agent "$out/agents/linux_$cpu" linux $cpu
        compile mutagen "$out/programs/linux_$cpu" linux $cpu
    done
    targets="linux_amd64=x86_64-unknown-linux-musl linux_arm64=aarch64-unknown-linux-musl"
    if [ -n "$macs" ]; then
        cp "$macs/darwin_amd64" "$macs/darwin_arm64" "$out/programs/"
        targets+=" darwin_amd64=x86_64-apple-darwin darwin_arm64=aarch64-apple-darwin"
    fi
    chmod 755 "$out"/agents/* "$out"/programs/*
    python3 -I "$here/pack.py" "$out/mutagen-agents.tar.gz" linux_amd64="$out/agents/linux_amd64" linux_arm64="$out/agents/linux_arm64"
    for pair in $targets; do
        program=$out/programs/${pair%%=*}
        python3 -I "$here/notices.py" "$out/src" "$program" "$out"/agents/linux_* >"$out/notices"
        python3 -I "$here/pack.py" "$out/files/cove-folder-$version-${pair#*=}.tar.gz" \
            mutagen="$program" mutagen-agents.tar.gz="$out/mutagen-agents.tar.gz" THIRD-PARTY-NOTICES="$out/notices"
    done
    "$here/check.sh" ${macs:+--all} "$out"/files/cove-folder-*.tar.gz >&2
    cd "$out/files"; sums cove-folder-*.tar.gz >"$out/SHA256SUMS"; mv "$out/SHA256SUMS" .
    ;;
*) usage ;;
esac
output version "$version"
# One number for all files, by which the next job knows them.
output sum "$(sha256 "$out/files/SHA256SUMS")"
