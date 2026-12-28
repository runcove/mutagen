#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# release.sh plan [<commit of our master>]    what is to be built? Nothing given: the VERSION in pin, if it is not published yet.
#                              A commit of master: the COMMIT in its pin. So only what one of us has merged is ever built.
#                              Prints go=true|false, commit=, upstream=, name=.
# release.sh check <directory> <name> <sum> <sum>    the files are those of both builds, whole, and nothing of that name exists
# release.sh publish <directory> <name> <commit>     publishes them. Uses gh.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
root=$(cd "$here/.." && pwd)

is_name() { [[ $1 =~ ^cove-v[0-9]+\.[0-9]+\.[0-9]+-cove[0-9]+(-[0-9a-f]{12})?$ ]]; }

unpublished() { # <name>
    local found
    found=$(git -C "$root" ls-remote origin "refs/tags/$1") || die "cannot ask for our own tags"
    [ -z "$found" ]
}

plan() {
    local what=$1 commit upstream='' name t
    if [ -z "$what" ]; then
        if [ -z "$VERSION" ]; then echo "pin names no version of upstream yet"; output go false; return; fi
        is_version "$VERSION" || die "VERSION in pin is not like v1.2.3"
        is_commit "$VERSION_COMMIT" || die "VERSION_COMMIT in pin is no commit"
        upstream=$VERSION commit=$VERSION_COMMIT name=cove-$VERSION-cove$BUILD
        if ! unpublished "$name"; then echo "$name is published"; output go false; return; fi
    elif is_commit "$what"; then
        git -C "$root" merge-base --is-ancestor "$what" HEAD 2>/dev/null || die "that is not a commit of our master"
        commit=$(git -C "$root" show "$what:cove/pin" | sed -nE 's/^COMMIT=([0-9a-f]{40})$/\1/p')
        is_commit "$commit" || die "that commit of master names no commit of upstream"
        t=$(mktemp -d) && [ -d "$t" ] || exit 1
        # shellcheck disable=SC2064 # now, not later: t is local
        trap "rm -rf '$t'" EXIT
        name=cove-v$("$here/source.sh" "$commit" "$t/src")
    else
        die "not a commit of 40 digits"
    fi
    is_name "$name" || die "that makes no name"
    unpublished "$name" || die "$name is published already, and a published version is never replaced. Other bytes need another BUILD in pin."
    output commit "$commit"; output upstream "$upstream"; output name "$name"; output go true
}

# GitHub refuses a release on a commit whose workflows are not master's of today, and says only "403" after everything else is done.
same_workflows() {
    git -C "$root" fetch -q origin master || die "cannot ask for our master"
    git -C "$root" diff --quiet HEAD FETCH_HEAD -- .github/workflows || die "the workflows on master have changed since this run began, so GitHub would refuse the release: run Release again"
}

check() {
    local dir=$1 name=$2
    is_name "$name" || die "not a name of ours"
    [[ $3 =~ ^[0-9a-f]{64}$ && $4 =~ ^[0-9a-f]{64}$ ]] || die "a build gave no checksum"
    [ "$3" = "$4" ] || die "two builds of the same commit gave different bytes"
    [ "$(sha256 "$dir/SHA256SUMS")" = "$3" ] || die "these are not the files that were built"
    (cd "$dir" && sha256sum --quiet --strict -c SHA256SUMS) || die "a file is not the one that was built"
    [ "$(cd "$dir" && find . -mindepth 1 | cut -c3- | LC_ALL=C sort)" = "$( (sed 's/^[0-9a-f]*  //' "$dir/SHA256SUMS"; echo SHA256SUMS) | LC_ALL=C sort)" ] || die "SHA256SUMS does not name every file"
    same_workflows
    "$here/check.sh" --all "$dir"/*.tar.gz
    [ -f "$dir/cove-folder-${name#cove-v}-x86_64-unknown-linux-musl.tar.gz" ] || die "the files are of another version"
    unpublished "$name" || die "$name is published already, and a published version is never replaced"
}

publish() {
    local dir=$1 name=$2 commit=$3 recipe notes draft want got kind=()
    is_name "$name" || die "not a name of ours"
    is_commit "$commit" || die "not a commit of 40 digits"
    unpublished "$name" || die "$name is published already, and a published version is never replaced"
    recipe=$(git -C "$root" rev-parse HEAD)
    # Built from master between two versions of upstream.
    [[ $name =~ -cove[0-9]+$ ]] || kind=(--prerelease)
    notes=$(mktemp)
    cat >"$notes" <<TEXT
Mutagen, built from [upstream's commit $commit](https://github.com/mutagen-io/mutagen/commit/$commit) without its \`sspl/\` folder. It differs in the version name, and it has Zstandard and XXH128 from free libraries.

- One archive for each kind of laptop: \`mutagen\`, its half for Linux VMs on both CPUs, and the licence texts of everything in them.
- **The Mac programs are not signed by anybody.** They are signed later, by a person, elsewhere; a signed one has another checksum than the one here.
- \`SHA256SUMS\` has the checksum of each file. Two separate machines built the same bytes.
- Where a file comes from: \`gh attestation verify <file> --repo ${GITHUB_REPOSITORY:-<this repository>} --signer-workflow ${GITHUB_REPOSITORY:-<this repository>}/.github/workflows/cove-release.yml\`.
- The recipe is this repository at $recipe; GitHub's "Source code" archives hold only that, not Mutagen.

This is not a release by the Mutagen project. Please do not report problems with it there.
TEXT
    # What an earlier run left: a draft has no tag, and nobody saw it.
    draft=$(gh release view "$name" --json isDraft --jq .isDraft 2>/dev/null || true)
    [ "$draft" != false ] || die "$name is published already, and a published version is never replaced"
    [ "$draft" != true ] || gh release delete "$name" --yes
    # First a draft with all files. The tag comes with the last command and not before: a tag here can never be taken back.
    gh release create "$name" --draft --target "$recipe" --title "Mutagen ${name#cove-v}" --notes-file "$notes" ${kind[@]+"${kind[@]}"} "$dir"/*.tar.gz "$dir/SHA256SUMS"
    want=$(cd "$dir" && wc -c ./*.tar.gz SHA256SUMS | sed -nE 's,^ *([0-9]+) (\./)?([^ ]+)$,\1 \3,p' | grep -v ' total$' | LC_ALL=C sort)
    got=$(gh release view "$name" --json assets --jq '.assets[] | "\(.size) \(.name)"' | LC_ALL=C sort)
    [ "$want" = "$got" ] || die "GitHub does not have all files whole: the draft stays a draft"
    gh release edit "$name" --draft=false
}

case ${1:-} in
plan) [ $# -le 2 ] || die "usage: release.sh plan [<commit of our master>]"; plan "${2:-}" ;;
check) [ $# = 5 ] || die "usage: release.sh check <directory> <name> <sum> <sum>"; check "$2" "$3" "$4" "$5" ;;
publish) [ $# = 4 ] || die "usage: release.sh publish <directory> <name> <commit>"; publish "$2" "$3" "$4" ;;
*) die "usage: release.sh plan | check | publish" ;;
esac
