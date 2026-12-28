#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# selftest-real.sh <new directory>: check.sh refuses REAL programs built with upstream's SSPL tag, two
# builds give the same bytes, and a wrong checksum in upstream's go.sum is seen. Fetches Mutagen and builds it.
# The SSPL programs stay in that directory and are never handed on.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
if [ $# != 1 ] || [ -e "$1" ]; then die "usage: selftest-real.sh <new directory>"; fi
mkdir -p "$1"; out=$(cd "$1" && pwd)
"$here/build.sh" pack "$COMMIT" "$out/good"
good=$(echo "$out"/good/files/*-x86_64-unknown-linux-musl.tar.gz)

"$here/build.sh" pack "$COMMIT" "$out/again"
cmp "$out/good/files/SHA256SUMS" "$out/again/files/SHA256SUMS" || die "two builds gave different bytes"
echo "ok   the same bytes twice"

mkdir "$out/sums"; cp "$out/good/src/go.mod" "$out/sums/"
# The right form and another value, for the first module.
awk 'NR == 1 { $3 = "h1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" } { print }' "$out/good/src/go.sum" >"$out/sums/go.sum"
if "$here/sums.sh" "$out/sums" 2>"$out/said"; then die "a wrong checksum in go.sum went through"; fi
grep -q "are not those of Go's database" "$out/said" || die "the wrong checksum was not seen"
echo "ok   refused: a go.sum that differs from Go's database"

mkdir "$out/whole"; cd "$out/whole"
plain_git init -q .; plain_git fetch -q --no-tags --depth 1 "$UPSTREAM" "$COMMIT"; plain_git checkout -q FETCH_HEAD
go_settings
export CGO_ENABLED=0
mkdir "$out/p" "$out/bad"
tar -xzf "$good" -C "$out/p" mutagen-agents.tar.gz THIRD-PARTY-NOTICES
for tags in mutagensspl mutagensspl,mutagenfanotify; do
    GOOS=linux GOARCH=amd64 go build -tags "mutagencli,$tags" -trimpath -buildvcs=false -ldflags='-s -w' -o "$out/p/mutagen" ./cmd/mutagen
    rm -f "$out/bad/$(basename "$good")"
    python3 -I "$here/pack.py" "$out/bad/$(basename "$good")" mutagen="$out/p/mutagen" mutagen-agents.tar.gz="$out/p/mutagen-agents.tar.gz" THIRD-PARTY-NOTICES="$out/p/THIRD-PARTY-NOTICES"
    if "$here/check.sh" "$out/bad/$(basename "$good")" 2>"$out/said"; then die "a program with $tags went through"; fi
    grep -q 'has code of the SSPL folder' "$out/said" || die "$tags: the code was not seen"
    grep -q 'built with an SSPL tag' "$out/said" || die "$tags: the tag was not seen"
    echo "ok   refused: a real program built with $tags"
done

# What a Mac program built on Linux would be: it does not see changes.
mac=$out/bad/$(basename "$good" x86_64-unknown-linux-musl.tar.gz)aarch64-apple-darwin.tar.gz
(cd "$out/good/src" && GOOS=darwin GOARCH=arm64 go build -tags mutagencli -trimpath -buildvcs=false -ldflags='-s -w' -o "$out/p/mutagen" ./cmd/mutagen)
python3 -I "$here/pack.py" "$mac" mutagen="$out/p/mutagen" mutagen-agents.tar.gz="$out/p/mutagen-agents.tar.gz" THIRD-PARTY-NOTICES="$out/p/THIRD-PARTY-NOTICES"
if "$here/check.sh" "$mac" 2>"$out/said"; then die "a Mac program without FSEvents went through"; fi
grep -q 'cannot watch files on a Mac' "$out/said" || die "the missing FSEvents was not seen"
echo "ok   refused: a real Mac program built without FSEvents"
