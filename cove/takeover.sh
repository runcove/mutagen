#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# takeover.sh find <newest|version>       is there something newer upstream than in `pin`: a commit of its default branch, or a version?
#                                       Prints new=true|false, commit=, version=, count=.
# takeover.sh propose <newest|version> <commit> [<version>]   opens or updates OUR pull request for it. Only after everything was green.
# takeover.sh red <newest|version>      something failed: says so in our open pull request, if there is one.
# Nothing here changes master: a person merges. Upstream's code is never pushed by us; a proposal changes `pin` and nothing else.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
root=$(cd "$here/.." && pwd)

find_newest() {
    local t new
    is_commit "$COMMIT" || die "pin names no commit"
    t=$(mktemp -d) && [ -d "$t" ] || exit 1
    # shellcheck disable=SC2064 # now, not later: t is local
    trap "rm -rf '$t'" EXIT
    plain_git init -q --bare "$t"
    # Commits and no files: enough to see that upstream went forward from where we are.
    plain_git -C "$t" fetch -q --no-tags --filter=tree:0 "$UPSTREAM" HEAD || die "cannot fetch upstream"
    new=$(plain_git -C "$t" rev-parse FETCH_HEAD)
    is_commit "$new" || die "upstream names no commit"
    if [ "$new" = "$COMMIT" ]; then output new false; return; fi
    output commit "$new"
    plain_git -C "$t" merge-base --is-ancestor "$COMMIT" "$new" 2>/dev/null ||
        die "upstream's default branch no longer contains the commit we are at: its history was rewritten, or it went back. A person has to look."
    output count "$(plain_git -C "$t" rev-list --count "$COMMIT..$new")"
    output new true
}

older() { [ "$1" != "$2" ] && [ "$(printf '%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]; }

find_version() {
    local all newest commit
    all=$(plain_git ls-remote --tags "$UPSTREAM" 'v*') || die "cannot ask for upstream's tags"
    # Everything that is not v<digits>.<digits>.<digits> is dropped here, unread and unprinted.
    newest=$(cut -f2 <<<"$all" | sed -nE 's,^refs/tags/(v[0-9]+\.[0-9]+\.[0-9]+)$,\1,p' | sort -V | tail -1)
    is_version "$newest" || die "upstream has no version"
    if older "$newest" "v$FIRST"; then echo "upstream's newest version is $newest: older than $FIRST, the first we build"; output new false; return; fi
    # A signed tag has two lines: the commit is the one with ^{}.
    commit=$(awk -v a="refs/tags/$newest" '$2 == a "^{}" { peeled = $1 } $2 == a { plain = $1 } END { print peeled ? peeled : plain }' <<<"$all")
    is_commit "$commit" || die "upstream's version has no commit"
    if [ "$newest" = "$VERSION" ]; then
        [ "$commit" = "$VERSION_COMMIT" ] || die "upstream has moved its tag $newest to another commit. A person has to look."
        output new false; return
    fi
    if [ -n "$VERSION" ] && older "$newest" "$VERSION"; then echo "upstream's newest version is older than ours"; output new false; return; fi
    output commit "$commit"; output version "$newest"; output new true
}

# The number of our own open pull request from that branch, or nothing. One from somebody else's fork does not count.
open_one() {
    local n
    n=$(gh pr list --state open --base master --head "$1" --json number,isCrossRepository --jq '[.[] | select(.isCrossRepository | not)][0].number // empty')
    [[ $n =~ ^[0-9]*$ ]] || die "gh gave no number"
    echo "$n"
}

# Something was red: the failed run says so by itself. If a pull request is open, it says so too, in one comment that each run renews.
red() {
    local number r table=''
    case $1 in newest | version) ;; *) die "newest or version" ;; esac
    [[ $RESULTS =~ ^[a-z\ =-]+$ ]] || die "RESULTS has something else than names and results"
    [ -z "${COMMIT_TRIED:-}" ] || is_commit "$COMMIT_TRIED" || die "not a commit"
    number=$(open_one "follow-upstream-$1")
    [ -n "$number" ] || return 0
    for r in $RESULTS; do table+="| ${r%%=*} | ${r#*=} |"$'\n'; done
    gh pr comment "$number" --edit-last --create-if-none --body "**The last run was red:** $RUN_URL${COMMIT_TRIED:+, for $WEB/commit/$COMMIT_TRIED}

| Job | Result |
|---|---|
$table
This pull request is unchanged: it still proposes the last commit that was green."
}

# Every branch and tag of our repository but the two that a take-over may write.
others() {
    local all
    all=$(git ls-remote origin 'refs/heads/*' 'refs/tags/*') || die "cannot ask for our own branches and tags"
    grep -vE $'\trefs/heads/follow-upstream-(newest|version)$' <<<"$all"
}

propose() {
    local kind=$1 new=$2 version=${3:-} branch base tip tree commit title what number parents before
    is_commit "$new" || die "not a commit of 40 digits"
    case $kind in
    newest)
        [ -z "$version" ] || die "a commit of the default branch has no version"
        title="Follow upstream's default branch"
        what="Upstream's default branch, from $COMMIT to $new${COUNT:+: $COUNT commit(s)}. [What changed]($WEB/compare/$COMMIT...$new). Merging publishes nothing."
        ;;
    version)
        is_version "$version" || die "not a version like v1.2.3"
        title="Upstream's version ${version#v}"
        what="Upstream published $version, its commit $new. [What changed]($WEB/compare/${VERSION_COMMIT:-$COMMIT}...$new). **Merging publishes it** as \`cove-$version-cove$BUILD\`."
        ;;
    *) die "newest or version" ;;
    esac
    [[ ${COUNT:-} =~ ^[0-9]*$ ]] || die "not a number"
    cd "$root"
    [ -z "$(git status --porcelain)" ] || die "there are other changes here"
    before=$(others)
    base=$(git rev-parse HEAD)
    [ "$(git ls-remote origin refs/heads/master | cut -f1)" = "$base" ] || die "master has moved since the tests began: the next run tests again"
    python3 -I - "$here/pin" "$kind" "$new" "$version" <<'PY'
import re, sys
path, kind, new, version = sys.argv[1:]
text = open(path).read()
for key, value in {"COMMIT": new}.items() if kind == "newest" else {"VERSION": version, "VERSION_COMMIT": new}.items():
    text, n = re.subn(rf"^{key}=[0-9a-z.]*$", f"{key}={value}", text, flags=re.M)
    if n != 1:
        sys.exit(f"takeover.sh: pin does not have one line {key}=")
open(path, "w").write(text)
PY
    [ "$(git diff --name-only)" = cove/pin ] || die "something else than pin would change"
    git add cove/pin; tree=$(git write-tree); git reset -q --hard

    # The branch always goes forward, never by force, and always holds exactly master and the new lines of pin:
    # whatever somebody else pushed to it is not in the proposal.
    branch=follow-upstream-$kind
    tip=$(git ls-remote origin "refs/heads/$branch" | cut -f1)
    parents=(-p "$base")
    if [ -n "$tip" ]; then
        git fetch -q origin "refs/heads/$branch"
        if git merge-base --is-ancestor "$base" "$tip"; then parents=(-p "$tip"); else parents=(-p "$tip" -p "$base"); fi
    fi
    if [ -n "$tip" ] && [ "$(git rev-parse "$tip^{tree}")" = "$tree" ] && [ ${#parents[@]} = 2 ]; then
        echo "the branch is up to date"
    else
        commit=$(git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
            commit-tree "$tree" "${parents[@]}" -m "$title" -m "Upstream's commit $new. Its tests, all builds and the checks of the finished files were green.")
        git push -q origin "$commit:refs/heads/$branch"
    fi

    body="$what

**All green for exactly that commit** in $RUN_URL: upstream's tests and ours on Linux and macOS, every program built, every finished file checked. A pull request opened by a workflow starts no checks of its own, so that run is the proof.

Before you merge: the only file changed is \`cove/pin\`, the commit there is the one above, and you have looked at what changed upstream. Green says that it works, not that it means well.

The next run updates this pull request. If a newer commit of upstream's is red, a comment says so and this stays as it is."
    number=$(open_one "$branch")
    if [ -n "$number" ]; then gh pr edit "$number" --title "$title" --body "$body"; else gh pr create --base master --head "$branch" --title "$title" --body "$body"; fi
    # The token could write more than that: no token can be limited to one branch.
    [ "$(others)" = "$before" ] || die "another branch or a tag changed while this ran. If no person and no release did it, a person has to look."
}

WEB=https://github.com/mutagen-io/mutagen
case ${1:-} in
find) case ${2:-} in newest) find_newest ;; version) find_version ;; *) die "find newest or version" ;; esac ;;
propose) [ $# = 3 ] || [ $# = 4 ] || die "usage: takeover.sh propose <newest|version> <commit> [<version>]"; shift; propose "$@" ;;
red) red "${2:-}" ;;
*) die "usage: takeover.sh find | propose | red" ;;
esac
