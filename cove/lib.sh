# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# lib.sh: what the scripts here share. Read with `.`.
# Text that upstream chose (tag names, file contents) is never printed and never part of a command: only commits
# (40 hex digits) and versions made of digits and dots come out of these functions.
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
die() { echo "$(basename "$0"): $*" >&2; exit 1; }
# pin is read as a piece of shell, and a pull request can change it: so first, that it holds its seven values and nothing else.
if grep -qvE '^(#.*|UPSTREAM=https://[A-Za-z0-9./_-]+|(COMMIT|VERSION_COMMIT)=[0-9a-f]{40}|VERSION=v[0-9]+\.[0-9]+\.[0-9]+|VERSION=|VERSION_COMMIT=|GO=go[0-9]+(\.[0-9]+)+|BUILD=[1-9][0-9]*|FIRST=[0-9]+\.[0-9]+\.[0-9]+)$' "$here/pin" ||
    [ "$(sed -n 's/^\([A-Z_]*\)=.*/\1/p' "$here/pin" | LC_ALL=C sort | tr '\n' ' ')" != "BUILD COMMIT FIRST GO UPSTREAM VERSION VERSION_COMMIT " ]; then
    die "pin does not have the form it should"
fi
# shellcheck source=cove/pin
. "$here/pin"
UPSTREAM=${COVE_UPSTREAM:-$UPSTREAM} # the tests name a repository of their own

is_commit() { [[ $1 =~ ^[0-9a-f]{40}$ ]]; }
is_version() { [[ $1 =~ ^v(0|[1-9][0-9]{0,5})(\.(0|[1-9][0-9]{0,5})){2}$ ]]; }

# git without anybody's settings, for upstream's repository.
plain_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 git "$@"; }

# Go with every setting that matters said here. Modules come from the public proxy; its sums are checked.
go_settings() {
    local first
    # GitHub's Macs have Go only in folders that variables like GOROOT_1_25_ARM64 name. The oldest is taken: it then fetches the Go in
    # pin itself, compared with Go's checksum database.
    if ! command -v go >/dev/null; then
        first=("${!GOROOT_1_@}")
        [ ${#first[@]} -gt 0 ] || die "there is no Go here"
        PATH=${!first}/bin:$PATH
        command -v go >/dev/null || die "there is no Go in the folder that ${first[0]} names"
    fi
    unset GOROOT GOPRIVATE GONOPROXY GONOSUMDB GOINSECURE GOEXPERIMENT GOAMD64 GOARM64
    export GOTOOLCHAIN=$GO GOENV=off GOWORK=off GOFLAGS=-mod=readonly GOPROXY=${COVE_GOPROXY:-https://proxy.golang.org} GOSUMDB=sum.golang.org
}

sha256() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }

# A line for the next job, on a runner. Values are checked by the caller.
output() { echo "$1=$2"; [ -z "${GITHUB_OUTPUT:-}" ] || echo "$1=$2" >>"$GITHUB_OUTPUT"; }
