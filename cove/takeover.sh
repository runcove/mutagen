#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# takeover.sh find <newest|version>       is there something newer upstream than in `pin`: a commit of its default branch, or a version?
#                                       Prints new=true|false, commit=, version=, count=.
# takeover.sh propose <newest|version> <commit> [<version>]   pushes OUR branch for it, and writes into the run's summary how a
#                                       person opens the pull request. Only after everything was green.
# takeover.sh summary <newest|version>  not everything was green: writes into the run's summary for which commit, and what failed.
# takeover.sh pin [<commit>]            pin has the right form and names what upstream really has. With the commit that a pull request
#                                       goes on top of: a new commit or version in pin is what the newest daily run found green.
# Nothing here changes master or opens a pull request: a person does. Upstream's code is never pushed by us; a proposal changes
# `pin` and nothing else.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
root=$(cd "$here/.." && pwd)

# Upstream's default branch in the folder $history: commits and no files, enough to see what comes after what.
fetch_history() {
    history=$(mktemp -d) && [ -d "$history" ] || exit 1
    trap 'rm -rf "$history"' EXIT
    plain_git init -q --bare "$history"
    plain_git -C "$history" fetch -q --no-tags --filter=tree:0 "$UPSTREAM" HEAD || die "cannot fetch upstream"
}
is_before() { plain_git -C "$history" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

# The commit of a tag, out of what ls-remote says. A signed tag has two lines there: the commit is the one with ^{}.
tag_commit() { awk -v a="refs/tags/$1" '$2 == a "^{}" { peeled = $1 } $2 == a { plain = $1 } END { print peeled ? peeled : plain }'; }

find_newest() {
    local new
    is_commit "$COMMIT" || die "pin names no commit"
    fetch_history
    new=$(plain_git -C "$history" rev-parse FETCH_HEAD)
    is_commit "$new" || die "upstream names no commit"
    if [ "$new" = "$COMMIT" ]; then output new false; return; fi
    output commit "$new"
    is_before "$COMMIT" "$new" ||
        die "upstream's default branch no longer contains the commit we are at: its history was rewritten, or it went back. A person has to look."
    output count "$(plain_git -C "$history" rev-list --count "$COMMIT..$new")"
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
    commit=$(tag_commit "$newest" <<<"$all")
    is_commit "$commit" || die "upstream's version has no commit"
    if [ "$newest" = "$VERSION" ]; then
        [ "$commit" = "$VERSION_COMMIT" ] || die "upstream has moved its tag $newest to another commit. A person has to look."
        output new false; return
    fi
    if [ -n "$VERSION" ] && older "$newest" "$VERSION"; then echo "upstream's newest version is older than ours"; output new false; return; fi
    output commit "$commit"; output version "$newest"; output new true
}

summary() { cat >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"; }

# The run named by a commit that `propose` made, or nothing. Nothing else of the message is printed.
run_of() { git -C "$root" log -1 --format=%B "$1" | grep -E "^Run: $OURS/actions/runs/[0-9]+\$" | tail -1 | cut -d' ' -f2; }

# A run that is not green, for the person who looks at it. The jobs' own logs say why.
not_green() {
    local r
    case $1 in newest | version) ;; *) die "newest or version" ;; esac
    [[ $RESULTS =~ ^[a-z\ =-]+$ ]] || die "RESULTS has something else than names and results"
    [ -z "${COMMIT_TRIED:-}" ] || is_commit "$COMMIT_TRIED" || die "not a commit"
    {
        if [[ $RESULTS == *=cancelled* && $RESULTS != *=failure* ]]; then
            echo "## Did not run to its end: upstream's $1"
            echo
            echo "**Nothing was found to be wrong.** A job was cancelled: by a person, after too long a time, or because GitHub had no free machine for it. Start the run again."
        else
            echo "## Red: upstream's $1"
        fi
        echo
        if [ -n "${COMMIT_TRIED:-}" ]; then echo "For upstream's commit [$COMMIT_TRIED]($WEB/commit/$COMMIT_TRIED)."; else echo "It stopped before it knew a commit of upstream's."; fi
        echo
        echo "| Job | Result |"
        echo "|---|---|"
        for r in $RESULTS; do echo "| ${r%%=*} | ${r#*=} |"; done
        echo
        if [[ " $RESULTS " == *" propose=success "* ]]; then
            echo "**The branch \`follow-upstream-$1\` has this commit:** its tests and builds were green. Only another job did not end well. Run that one again before you merge: the check \`pin\` asks for a run that is all green."
            return
        fi
        echo "**If there is a branch \`follow-upstream-$1\`, it does not show this.** Unless \`propose\` is what failed, it still holds an older commit that was green. Merge nothing from it before it is known why this run is not green."
    } | summary
}

# The newest daily run is green, all of it, and it tested this commit: the name of its job `propose` ends with it.
# This asks GitHub, and not the branch: whoever can push there could write anything into it.
# Only a run that the clock or a person of ours started counts. GitHub also lists the runs of a pull request from somebody's fork
# here, under the name of the fork's branch, and such a pull request brings its own copy of the workflow.
newest_run_tested() { # <newest|version> <commit>
    local run id state jobs
    run=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/cove-takeover.yml/runs?branch=master&per_page=100" --jq '[.workflow_runs[] | select((.event == "schedule" or .event == "workflow_dispatch") and .head_repository.full_name == env.GITHUB_REPOSITORY)][0] | "\(.id) \(.status)-\(.conclusion)"') || die "cannot ask for the newest run of Follow upstream"
    read -r id state <<<"$run"
    [[ $id =~ ^[0-9]+$ ]] || die "there is no run of Follow upstream"
    [ "$state" = completed-success ] || die "the newest run of Follow upstream is not green, or not finished: $OURS/actions/runs/$id"
    jobs=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=100" --jq '.jobs[] | select(.conclusion == "success") | .name') || die "cannot ask for the jobs of that run"
    grep -qxF "$1 / propose $2" <<<"$jobs" || die "the newest run of Follow upstream did not test this commit as upstream's $1: $OURS/actions/runs/$id"
    echo "Upstream's $1, $2: tested in $OURS/actions/runs/$id, the newest run of *Follow upstream*, and all green." | summary
}

check_pin() {
    local under=${1:-} old all
    fetch_history
    # Not just "can it be fetched": GitHub hands out a commit of anybody's fork of upstream under upstream's name.
    is_before "$COMMIT" FETCH_HEAD || die "COMMIT in pin is not in upstream's default branch"
    if [ -n "$VERSION$VERSION_COMMIT" ]; then
        if ! is_version "$VERSION" || ! is_commit "$VERSION_COMMIT"; then die "pin has only one of VERSION and VERSION_COMMIT"; fi
        all=$(plain_git ls-remote --tags "$UPSTREAM" 'v*') || die "cannot ask for upstream's tags"
        [ "$(tag_commit "$VERSION" <<<"$all")" = "$VERSION_COMMIT" ] || die "VERSION_COMMIT in pin is not the commit of upstream's tag $VERSION"
    fi
    echo "pin names what upstream has"
    [ -n "$under" ] || return 0
    old=$(git -C "$root" show "$under:cove/pin") || die "cannot read the pin before this change"
    grep -qxF "COMMIT=$COMMIT" <<<"$old" || newest_run_tested newest "$COMMIT"
    if [ -n "$VERSION" ] && ! { grep -qxF "VERSION=$VERSION" <<<"$old" && grep -qxF "VERSION_COMMIT=$VERSION_COMMIT" <<<"$old"; }; then newest_run_tested version "$VERSION_COMMIT"; fi
}

# Every branch and tag of our repository but the two that a take-over may write.
others() {
    local all
    all=$(git ls-remote origin 'refs/heads/*' 'refs/tags/*') || die "cannot ask for our own branches and tags"
    grep -vE $'\trefs/heads/follow-upstream-(newest|version)$' <<<"$all"
}

propose() {
    local kind=$1 new=$2 version=${3:-} branch base tip tree commit title what body link parents before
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
    if [ -n "$tip" ] && [ "$(git rev-parse "$tip^{tree}")" = "$tree" ] && [ ${#parents[@]} = 2 ] && run_of "$tip" >/dev/null; then
        echo "the branch is up to date"
    else
        commit=$(git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
            commit-tree "$tree" "${parents[@]}" -m "$title" -m "Upstream's commit $new. Its tests, all builds and the checks of the finished files were green." -m "Run: $RUN_URL")
        git push -q origin "$commit:refs/heads/$branch"
    fi

    # The token could write more than that: no token can be limited to one branch.
    [ "$(others)" = "$before" ] || die "another branch or a tag changed while this ran. If no person and no release did it, a person has to look."

    body="$what

**All green for exactly that commit** in $RUN_URL: upstream's tests and ours on Linux and macOS, every program built, every finished file checked.

Before you merge, follow \"Each day\" in \`cove/README.md\`: a newer run may be red, and the branch may have moved on since this text was written. Green says that it works, not that it means well."
    link=$(python3 -I -c 'import sys, urllib.parse as u; print(sys.argv[1] + "?" + u.urlencode({"quick_pull": 1, "title": sys.argv[2], "body": sys.argv[3]}))' "$OURS/compare/master...$branch" "$title" "$body")
    summary <<TEXT
## Green: $title

The branch \`$branch\` has it. No workflow may open a pull request here, so a person does: **[open it, with title and text filled in]($link)**, or

\`\`\`sh
gh pr create --repo $GITHUB_REPOSITORY --base master --head $branch --title "$title" --body-file - <<'END'
$body
END
\`\`\`

Is one open from this branch already? Then it has moved on with the branch. Give it this title and text with \`gh pr edit $branch\` in the place of \`gh pr create\`, without \`--base\` and \`--head\`. Then close and reopen it: a workflow's push starts no checks.
TEXT
}

WEB=https://github.com/mutagen-io/mutagen
# Set by GitHub in every job.
OURS=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:=runcove/mutagen}
RUN_URL=$OURS/actions/runs/${GITHUB_RUN_ID:-0}
case ${1:-} in
find) case ${2:-} in newest) find_newest ;; version) find_version ;; *) die "find newest or version" ;; esac ;;
propose) [ $# = 3 ] || [ $# = 4 ] || die "usage: takeover.sh propose <newest|version> <commit> [<version>]"; shift; propose "$@" ;;
summary) not_green "${2:-}" ;;
pin) [ $# -le 2 ] || die "usage: takeover.sh pin [<commit>]"; check_pin "${2:-}" ;;
*) die "usage: takeover.sh find | propose | summary | pin" ;;
esac
