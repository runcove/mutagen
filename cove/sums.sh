#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# sums.sh <source>: every module upstream names has the checksum that Go's public database has for it.
# Go asks that database only about modules missing from go.sum, and go.sum is upstream's, with our two lines from `raised`. So we ask about all of them.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
if [ $# != 1 ] || [ ! -f "$1/go.sum" ]; then die "usage: sums.sh <source>"; fi
go_settings
t=$(mktemp -d) && [ -d "$t" ] || exit 1
trap 'rm -rf "$t"' EXIT
cp "$1/go.mod" "$t/go.mod"
(cd "$t" && GOFLAGS=-mod=mod go mod download -json) >"$t/modules.json" || die "a module is not what Go's checksum database says, or cannot be fetched"
python3 -I - "$1/go.sum" "$t/modules.json" <<'PY'
import json, sys
theirs = {}
for line in open(sys.argv[1], encoding="utf-8"):
    module, version, sum_ = line.split()
    theirs[module, version] = sum_
text, at, seen, bad = open(sys.argv[2], encoding="utf-8").read(), 0, 0, 0
decoder = json.JSONDecoder()
while text[at:].strip():
    at += len(text[at:]) - len(text[at:].lstrip())
    m, at = decoder.raw_decode(text, at)
    for version, sum_ in ((m["Version"], m["Sum"]), (m["Version"] + "/go.mod", m["GoModSum"])):
        seen += 1
        if theirs.get((m["Path"], version), sum_) != sum_:
            bad += 1
if not seen or bad:
    sys.exit(f"sums.sh: {bad} of {seen} checksums in upstream's go.sum are not those of Go's database")
print(f"ok: {seen} checksums agree with Go's database")
PY
