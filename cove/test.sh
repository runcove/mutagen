#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# test.sh <upstream commit> <new directory> [<version>]: upstream's own tests and ours. THIS RUNS UPSTREAM'S CODE.
# Not run: what needs Docker, an SSH server, other disks or the SSPL folder. Upstream's tests skip those by themselves.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# = 2 ] || [ $# = 3 ] || die "usage: test.sh <commit> <new directory> [<version>]"
version=$("$here/source.sh" "$@")
cd "$2"
go_settings
case $(uname -s) in Darwin) export CGO_ENABLED=1 ;; *) export CGO_ENABLED=0 ;; esac
# The tests from end to end keep Go's own source folder the same in two places, and need one they may write to.
# The toolchain that Go fetched for itself is read-only.
cp -R "$(go env GOROOT)" "$PWD.go"; chmod -R u+w "$PWD.go"
export GOROOT=$PWD.go GOTOOLCHAIN=local PATH="$PWD.go/bin:$PATH"
[ "$(go env GOVERSION)" = "$GO" ] || die "not the Go in pin"
# They start the programs from this folder.
go run scripts/build.go --mode=local
[ "$(build/mutagen version)" = "$version" ] || die "the program does not say it is $version"
MUTAGEN_TEST_END_TO_END=full go test -count=1 -p 2 -timeout 25m ./pkg/... ./cmd/...
# Ours once more by name: a test that is not there would be green above.
tests=$(cd "$here/overlay" && find . -name '*_test.go' -exec sed -n 's/^func \(Test[A-Za-z0-9]*\)(.*/\1/p' {} +)
folders=$(cd "$here/overlay" && find . -name '*_test.go' -exec dirname {} + | sort -u)
# shellcheck disable=SC2086 # one word for each folder
go test -count=1 -v -run "^($(paste -sd'|' - <<<"$tests"))\$" $folders | tee build/ours.log
[ "$(sed -n 's/^--- PASS: \([A-Za-z0-9]*\) .*/\1/p' build/ours.log | sort)" = "$(sort <<<"$tests")" ] || die "not every test of ours ran"
