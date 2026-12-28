#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# selftest.sh: our own scripts refuse what they must, and the workflows have only the rights they should.
# Against made-up repositories in a temporary folder. Needs git, jq, python3 with yaml, and Go for two of the cases.
# shellcheck disable=SC2016 # texts with $ and ` that must stay as they are
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d) && [ -d "$t" ] || exit 2
trap 'rm -rf "$t" "${cache:-$t}/cache/download/cove.invalid"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.org GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.org
unset GITHUB_OUTPUT
export GITHUB_SERVER_URL=https://example.org GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=1 GITHUB_STEP_SUMMARY=$t/summary
failed=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; sed 's/^/       /' "$t/out"; failed=1; }
runs() { local what=$1; shift; if "$@" >"$t/out" 2>&1; then ok "$what"; else bad "$what"; fi; }
says() { local what=$1 text=$2; shift 2; if "$@" >"$t/out" 2>&1 && grep -qF -- "$text" "$t/out"; then ok "$what"; else bad "$what"; fi; }
refuses() { local what=$1 why=$2; shift 2; if "$@" >"$t/out" 2>&1; then bad "$what (went through)"; elif grep -qF -- "$why" "$t/out"; then ok "$what"; else bad "$what (another reason)"; fi; }
same() { echo "$2 / $3" >"$t/out"; if [ "$2" = "$3" ]; then ok "$1"; else bad "$1"; fi; }

# --- Upstream, made up: a small Go module laid out like Mutagen, with workflows of its own.
up=$t/upstream
git init -q -b master "$up"
method=pkg/synchronization/compression/zstandard_nosspl.go # one of the files that ours take the place of
mkdir -p "$up"/{pkg/mutagen,sspl,scripts,cmd/mutagen,pkg/synchronization/{endpoint/local,compression},.github/workflows}
# It names a library, made up as well, that our scripts raise. v1.2.0 needs a second one.
cache=$(go env GOMODCACHE); export COVE_GOPROXY=file://$t/proxy,https://proxy.golang.org
library() { # <name> <version> [<what it requires>]: puts it on a proxy of our own, and prints its two lines for a go.sum
    local at=$t/proxy/cove.invalid/$1/@v; mkdir -p "$at"
    printf 'module cove.invalid/%s\n\ngo 1.25\n%s' "$1" "${3:+$'\n'require $3$'\n'}" >"$at/$2.mod"
    echo "{\"Version\": \"$2\"}" >"$at/$2.info"
    python3 -I -c 'import base64, hashlib, sys
module, path = sys.argv[1:]
line = hashlib.sha256(open(path, "rb").read()).hexdigest() + "  go.mod\n"
print(f"{module} h1:{43 * chr(65)}=\n{module}/go.mod h1:{base64.b64encode(hashlib.sha256(line.encode()).digest()).decode()}")' "cove.invalid/$1 $2" "$at/$2.mod"
}
names() { printf 'module github.com/mutagen-io/mutagen\n\ngo 1.25.0\n\nrequire (\n\tcove.invalid/lib %s\n)\n' "$1" >"$up/go.mod"; library lib "$1" >"$up/go.sum"; }
names v1.0.0
number() { printf 'package mutagen\n\nimport "fmt"\n\nconst (\n\tVersionMajor = 0\n\tVersionMinor = %s\n\tVersionPatch = 0\n\tVersionTag = "%s"\n)\n\nfunc Version() string {\n\treturn fmt.Sprintf("%%d.%%d.%%d-%%s", VersionMajor, VersionMinor, VersionPatch, VersionTag)\n}\n' "$1" "$2" >"$up/pkg/mutagen/version.go"; }
number 19 dev
printf 'package main\n\nimport (\n\t"fmt"\n\n\t"github.com/mutagen-io/mutagen/pkg/mutagen"\n)\n\nfunc main() { fmt.Println(mutagen.Version()) }\n' >"$up/cmd/mutagen/main.go"
printf 'package main\n\nimport "os/exec"\n\nfunc main() {\n\tif exec.Command("go", "build", "-o", "build/mutagen", "./cmd/mutagen").Run() != nil {\n\t\tpanic("no build")\n\t}\n}\n' >"$up/scripts/build.go"
printf 'package local\n' >"$up/pkg/synchronization/endpoint/local/local.go"
printf 'package compression\n\nconst Has = false\n' >"$up/$method"
echo x >"$up/sspl/x.go"; echo 'on: push' >"$up/.github/workflows/ci.yml"
git -C "$up" add -A
commit() { git -C "$up" add -A; git -C "$up" commit -q -m "$1"; git -C "$up" rev-parse HEAD; }
first=$(commit one)

# --- The fork, made up: a bare repository that, as GitHub does, refuses a push that touches a workflow.
work=$t/work
git init -q -b master "$work"
cp -R "$here" "$work/cove"; rm -rf "$work/cove/overlay"
mkdir -p "$work"/cove/overlay/pkg/synchronization/{endpoint/local,compression}
printf 'package compression\n\nconst Has = true\n' >"$work/cove/overlay/$method"
(cd "$up"; sha256sum "$method" 2>/dev/null || shasum -a 256 "$method") >"$work/cove/replaced"
library lib v1.1.0 >"$work/cove/raised"
printf 'package local\n\nimport "testing"\n\nfunc TestBorderHere(t *testing.T) {}\n' >"$work/cove/overlay/pkg/synchronization/endpoint/local/border_test.go"
# Whatever our own pin says today, these tests begin at the same place.
sed -i.bak -e "s/^COMMIT=.*/COMMIT=$first/" -e 's/^VERSION=.*/VERSION=/' -e 's/^VERSION_COMMIT=.*/VERSION_COMMIT=/' -e 's/^BUILD=.*/BUILD=1/' -e 's/^FIRST=.*/FIRST=0.19.0/' "$work/cove/pin"; rm "$work/cove/pin.bak"
git -C "$work" add -A; git -C "$work" commit -q -m ours
git clone -q --bare "$work" "$t/fork.git"
git -C "$work" remote add origin "$t/fork.git"
printf '#!/bin/sh\nwhile read -r old new ref; do\n  git diff --name-only "$old" "$new" | grep "^.github/workflows" && exit 1\ndone\nexit 0\n' >"$t/fork.git/hooks/pre-receive"
printf '#!/bin/sh\n[ ! -e "%s/stray" ] || git tag stray master\n' "$t" >"$t/fork.git/hooks/post-receive"
chmod +x "$t/fork.git/hooks/pre-receive" "$t/fork.git/hooks/post-receive"
export COVE_UPSTREAM=$up
c=$work/cove
main() { git -C "$t/fork.git" rev-parse master; }

# --- gh, made up: it writes down what it was asked, and a release makes its tag in the fork.
mkdir "$t/bin"
cat >"$t/bin/gh" <<GH
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$t/gh.log"
if [ "\$1" = api ]; then
    for last; do :; done
    case "\$*" in *cove-takeover.yml/runs*) jq -r "\$last" "$t/runs.json" ;; *actions/runs/8/jobs*) jq -r "\$last" "$t/jobs.json" ;; *) exit 1 ;; esac
    exit
fi
case "\$1 \$2" in
"pr create") cat >"$t/body" ;;
"release create") [ ! -e "$t/no-upload" ] || { echo "upload failed"; exit 1; }; touch "$t/draft" ;;
"release delete") rm "$t/draft" ;;
"release view")
    case "\$*" in
    *isDraft*) if [ -e "$t/draft" ]; then echo true; else exit 1; fi ;;
    *) [ -e "$t/half" ] || (cd "$t/release" && for f in *; do echo "\$(wc -c <"\$f") \$f"; done) ;;
    esac ;;
"release edit") rm "$t/draft"; git -C "$t/fork.git" tag "\$3" master ;;
esac
GH
chmod +x "$t/bin/gh"; export PATH="$t/bin:$PATH"
: >"$t/gh.log"

echo "The take-over"
says "nothing new, nothing to do" "new=false" "$c/takeover.sh" find newest

# The whole chain, as the workflow orders it: one step red, and the next ones do not run.
chain() { # newest | version
    local out new version
    out=$("$c/takeover.sh" find "$1") || return 1
    new=$(sed -n 's/^commit=//p' <<<"$out"); version=$(sed -n 's/^version=//p' <<<"$out")
    rm -rf "$t/tested"; "$c/test.sh" "$new" "$t/tested" ${version:+"$version"} || return 1
    "$c/takeover.sh" propose "$1" "$new" ${version:+"$version"}
}
ours() { git -C "$t/fork.git" "$@"; }
pinned() { ours show "$1:cove/pin" | sed -n "s/^$2=//p"; }
begun=$(main)
echo 'on: [push, schedule]' >"$up/.github/workflows/ci.yml"; echo 'on: push' >"$up/.github/workflows/new.yml"
second=$(commit "upstream changes its own workflows")
runs "upstream changes its workflows: a green take-over is proposed all the same" chain newest
same "   our file is in the place of upstream's" "$(cat "$t/tested/$method")" "$(cat "$c/overlay/$method")"
same "   and the library is the version in raised, in go.mod and in go.sum" "$(grep -h cove.invalid "$t/tested/go.mod" "$t/tested/go.sum")" "$(printf '\tcove.invalid/lib v1.1.0\n'; cat "$c/raised")"
says "   its summary has a link that fills in the pull request" "https://example.org/o/r/compare/master...follow-upstream-newest?quick_pull=1&title=Follow+upstream%27s+default+branch&body=Upstream%27s" cat "$t/summary"
# The command in the summary, run as somebody would who copies it.
sed -n '/^```sh$/,/^```$/p' "$t/summary" | sed '1d;$d' >"$t/command"; bash "$t/command"
says "   and a command that opens it" "pr create --repo o/r --base master --head follow-upstream-newest --title Follow upstream's default branch --body-file -" cat "$t/gh.log"
says "   with a text that names the run which is its proof" "in https://example.org/o/r/actions/runs/1:" cat "$t/body"
says "   as its commit does" "Run: https://example.org/o/r/actions/runs/1" ours log -1 --format=%B follow-upstream-newest
same "   and it asked GitHub for nothing itself" "$(grep -c "" "$t/gh.log")" 1
same "   its branch has that commit" "$(pinned follow-upstream-newest COMMIT)" "$second"
same "   and one line of one file changed, nothing of upstream's was pushed" "$(ours diff --numstat master follow-upstream-newest)" "$(printf '1\t1\tcove/pin')"
same "   and master has not moved" "$(main)" "$begun"
tip=$(ours rev-parse follow-upstream-newest)
says "the next day, the same: the branch stays" "up to date" chain newest
same "   really" "$(ours rev-parse follow-upstream-newest)" "$tip"
git clone -q -b follow-upstream-newest "$t/fork.git" "$t/other"
git -C "$t/other" commit -q --allow-empty -m "somebody starts the checks again"; git -C "$t/other" push -q origin follow-upstream-newest
GITHUB_RUN_ID=2 runs "somebody pushed a commit without a change: the branch names a run again" chain newest
says "   the newest one" "Run: https://example.org/o/r/actions/runs/2" ours log -1 --format=%B follow-upstream-newest

echo x >"$up/more"; third=$(commit "one more")
touch "$t/stray"; refuses "a tag appears while it proposes" "or a tag changed" chain newest; rm "$t/stray"; ours tag -d stray >/dev/null
git -C "$t/other" pull -q; echo bad >"$t/other/cove/lib.sh"; git -C "$t/other" commit -qam "somebody else's change"; git -C "$t/other" push -q origin follow-upstream-newest
runs "upstream moves on, and somebody pushed to the branch" chain newest
same "   the proposal is at the newest commit" "$(pinned follow-upstream-newest COMMIT)" "$third"
same "   and is again master and that line only" "$(ours diff --numstat master follow-upstream-newest)" "$(printf '1\t1\tcove/pin')"
git -C "$t/other" fetch -q; git -C "$t/other" switch -q master; echo >>"$t/other/cove/README"; git -C "$t/other" add -A; git -C "$t/other" commit -qm "master moves"; git -C "$t/other" push -q origin master
refuses "master moved while the tests ran" "master has moved" "$c/takeover.sh" propose newest "$third"
git -C "$work" pull -q --ff-only origin master
runs "master moved, the next run: the branch goes forward without force" chain newest
same "   and is master and that line only" "$(ours diff --numstat master follow-upstream-newest)" "$(printf '1\t1\tcove/pin')"
git -C "$t/other" fetch -q; git -C "$t/other" merge -q --no-edit origin/follow-upstream-newest; git -C "$t/other" push -q origin master; git -C "$work" pull -q --ff-only origin master
says "a person merged it: nothing new" "new=false" "$c/takeover.sh" find newest

before=$(main) tip=$(ours rev-parse follow-upstream-newest)
printf 'package mutagen\n\nimport "testing"\n\nfunc TestRed(t *testing.T) { t.Fatal("red-by-design") }\n' >"$up/pkg/mutagen/red_test.go"
commit "a test that fails" >/dev/null
refuses "a red test of upstream's stops it" "red-by-design" chain newest
rm "$up/pkg/mutagen/red_test.go"

mkdir -p "$up/pkg/synchronization/endpoint/local"; printf 'package local\n' >"$up/pkg/synchronization/endpoint/local/border_test.go"
commit "a file where ours goes" >/dev/null
refuses "a file of upstream's in the place of ours stops it" "file of its own" chain newest
rm "$up/pkg/synchronization/endpoint/local/border_test.go"

cp "$up/$method" "$t/method"; echo '// more' >>"$up/$method"
commit "a file that ours takes the place of has changed" >/dev/null
refuses "a change of upstream's in a file that ours takes the place of stops it" "ours takes the place of: $method" chain newest
rm "$up/$method"; commit "and now it is gone" >/dev/null
refuses "   and so does one that is gone" "ours takes the place of: $method" chain newest
cp "$t/method" "$up/$method"; commit "it is back" >/dev/null
mv "$c/overlay/$method" "$t/ours"
refuses "a file to take the place of, and none of ours for it" "no file of ours" chain newest
mv "$t/ours" "$c/overlay/$method"

names v1.1.0; commit "upstream has the library as we raise it" >/dev/null
refuses "upstream has the version that we raise a library to" "the same or a newer version" chain newest
names v1.10.0; newer=$(commit "and a newer one")
refuses "   or a newer one" "the same or a newer version" chain newest
cp "$c/raised" "$t/raised"; : >"$c/raised"
runs "   and with nothing in raised it is upstream's" "$c/source.sh" "$newer" "$t/s2"
same "   really" "$(cat "$t/s2/go.mod" "$t/s2/go.sum")" "$(cat "$up/go.mod" "$up/go.sum")"
cp "$t/raised" "$c/raised"
printf 'module github.com/mutagen-io/mutagen\n\ngo 1.25.0\n' >"$up/go.mod"; : >"$up/go.sum"; commit "upstream does without the library" >/dev/null
refuses "upstream names the library no more" "does not name cove.invalid/lib" chain newest
names v1.0.0; commit "and names it again" >/dev/null
library other v1.0.0 >>"$up/go.sum"; commit "the sums of another library" >/dev/null
library lib v1.2.0 "cove.invalid/other v1.0.0" >"$c/raised"
refuses "a version that brings another module with it" "another module changes too" chain newest
sed 's|/go.mod h1:...|/go.mod h1:AAA|' "$t/raised" >"$c/raised"
refuses "a wrong sum in raised" "a sum in raised is wrong" chain newest
echo 'cove.invalid/lib latest' >"$c/raised"
refuses "no exact version in raised" "does not hold the two lines" chain newest
cp "$t/raised" "$c/raised"; names v1.0.0

sed -i.bak 's/^\tVersionTag = .*/\tVersionTag = buildTag/' "$up/pkg/mutagen/version.go"; rm "$up/pkg/mutagen/version.go.bak"
commit "the line we change looks different" >/dev/null
refuses "a change of upstream's that conflicts with our one line stops it" "does not fit" chain newest
number 19 dev

rm "$up/pkg/mutagen/version.go"; echo 'outside' >"$t/outside"; ln -s "$t/outside" "$up/pkg/mutagen/version.go"
commit "a link where we write" >/dev/null
refuses "a link in the place of a file we change stops it" "no pkg/mutagen/version.go" chain newest
same "   and nothing was written through it" "$(cat "$t/outside")" outside
rm "$up/pkg/mutagen/version.go"; number 19 dev; good=$(commit "good again")
same "   after all of these: master and the branch are as before" "$(main) $(ours rev-parse follow-upstream-newest)" "$before $tip"
refuses "a proposal of something that is no commit" "not a commit" "$c/takeover.sh" propose newest "\$(touch $t/pwned)"
refuses "a proposal of a version that is none" "not a version" "$c/takeover.sh" propose version "$good" 'v1.0.0;touch pwned'

git -C "$up" switch -q --orphan rewritten; echo x >"$up/x"; commit rewritten >/dev/null
refuses "upstream's history was rewritten" "was rewritten" "$c/takeover.sh" find newest
git -C "$up" switch -q -f master

echo "A version of upstream's"
cd "$t"
git -C "$up" tag v0.18.9
says "one older than the first we build is not followed" "new=false" "$c/takeover.sh" find version
# On a branch of its own, as upstream makes its versions.
git -C "$up" switch -q -c release-branch; number 19 ''; v19=$(commit "0.19.0"); git -C "$up" tag -a -m x v0.19.0
git -C "$up" switch -q master
# Names that would run something if they ever reached a shell, that sort last, and that look nearly right.
for name in 'v9.9.9$(touch${IFS}pwned)' 'v9.9.9;touch${IFS}pwned' 'v9.9.9`touch${IFS}pwned`' 'v9.9.9-rc1' 'v9.9' "v9.9.9'"; do git -C "$up" tag "$name"; done
says "the newest version is found among odd names" "version=v0.19.0" "$c/takeover.sh" find version
says "   with the commit behind the signed tag" "commit=$v19" "$c/takeover.sh" find version
if grep -qF 'touch' "$t/out"; then bad "   and the odd names are not printed"; else ok "   and the odd names are not printed"; fi
says "nothing is published while nobody has merged it" "go=false" "$c/release.sh" plan
runs "it is proposed" chain version
same "   in a branch of its own" "$(pinned follow-upstream-version VERSION) $(pinned follow-upstream-version VERSION_COMMIT)" "v0.19.0 $v19"
says "   and still not published" "go=false" "$c/release.sh" plan
refuses "   not by hand either" "not a commit of our master" "$c/release.sh" plan "$(ours rev-parse follow-upstream-version)"
git -C "$work" fetch -q; git -C "$work" merge -q --ff-only origin/follow-upstream-version; git -C "$work" push -q origin master
says "a person merged it: nothing new" "new=false" "$c/takeover.sh" find version
runs "pin, with a version: upstream has what it names" "$c/takeover.sh" pin
git -C "$up" tag -f v0.19.0 "$good" >/dev/null
refuses "upstream moves the tag of a version" "has moved its tag" "$c/takeover.sh" find version


echo "A pull request that changes pin"
refuses "upstream has moved the tag of its version" "not the commit of upstream's tag" "$c/takeover.sh" pin
git -C "$up" tag -f v0.19.0 "$v19" >/dev/null
under=$(git -C "$work" rev-parse HEAD^1) # master before the version was merged
run_with() { printf '{"id": %s, "event": "%s", "head_repository": {"full_name": "%s"}, "status": "%s", "conclusion": %s}' "$@"; } # <id> <event> <repository> <status> <conclusion>
latest() { # <status> <conclusion> <job> <its conclusion>: the newest daily run
    printf '{"workflow_runs": [%s]}' "$(run_with 8 schedule o/r "$1" "$2")" >"$t/runs.json"
    printf '{"jobs": [{"name": "version / find", "conclusion": "success"}, {"name": "%s", "conclusion": "%s"}]}' "$3" "$4" >"$t/jobs.json"
}
latest completed '"success"' "version / propose $v19" success; : >"$t/summary"
runs "a new version, and the newest daily run is green for it" "$c/takeover.sh" pin "$under"
says "   that run is named" "https://example.org/o/r/actions/runs/8" cat "$t/summary"
latest completed '"failure"' "version / propose $v19" success; refuses "the newest run is red" "not green" "$c/takeover.sh" pin "$under"
latest in_progress null "version / propose $v19" success; refuses "the newest run is not finished" "not finished" "$c/takeover.sh" pin "$under"
latest completed '"success"' "version / propose $second" success; refuses "it is green for another commit" "did not test this commit" "$c/takeover.sh" pin "$under"
latest completed '"success"' "newest / propose $v19" success; refuses "it is green for that commit, but not as a version" "did not test this commit" "$c/takeover.sh" pin "$under"
latest completed '"success"' "version / propose $v19" skipped; refuses "its job was skipped" "did not test this commit" "$c/takeover.sh" pin "$under"
latest completed '"success"' "version / propose $v19" success
printf '{"workflow_runs": [%s]}' "$(run_with 8 workflow_dispatch o/r completed '"success"')" >"$t/runs.json"; runs "a person started it" "$c/takeover.sh" pin "$under"
printf '{"workflow_runs": [%s]}' "$(run_with 8 pull_request o/r completed '"success"')" >"$t/runs.json"; refuses "it is the run of a pull request" "there is no run" "$c/takeover.sh" pin "$under"
printf '{"workflow_runs": [%s]}' "$(run_with 8 schedule x/r completed '"success"')" >"$t/runs.json"; refuses "it is the run of somebody's fork" "there is no run" "$c/takeover.sh" pin "$under"
printf '{"workflow_runs": [%s, %s]}' "$(run_with 9 pull_request x/r completed '"success"')" "$(run_with 8 schedule o/r completed '"failure"')" >"$t/runs.json"; refuses "a fork's green run above our red one" "actions/runs/8" "$c/takeover.sh" pin "$under"
echo '{"workflow_runs": []}' >"$t/runs.json"; refuses "there is no run" "there is no run" "$c/takeover.sh" pin "$under"
runs "a pull request that leaves pin alone needs none" "$c/takeover.sh" pin HEAD
sed "s/^COMMIT=.*/COMMIT=$first/" "$c/pin" >"$t/pin"; cp "$t/pin" "$c/pin"
latest completed '"success"' "newest / propose $first" success; runs "a new commit of the default branch is asked for as such" "$c/takeover.sh" pin HEAD
latest completed '"success"' "newest / propose $second" success; refuses "   and refused if another was tested" "did not test this commit" "$c/takeover.sh" pin HEAD
git -C "$work" checkout -q cove/pin
cp "$c/pin" "$t/pin"
try() { # <what> <reason> <sed command>
    sed "$3" "$t/pin" >"$c/pin"; refuses "$1" "$2" "$c/takeover.sh" pin; cp "$t/pin" "$c/pin"
}
try "a command in it" "the form it should" $'s/^BUILD=.*/&\\\ntouch pwned/'
try "a command in a value" "the form it should" 's/^BUILD=.*/BUILD=$(touch pwned)/'
try "a value twice" "the form it should" '/^BUILD=/p'
try "a value missing" "the form it should" '/^GO=/d'
try "a commit that is too short" "the form it should" 's/^COMMIT=.*/COMMIT=abc/'
try "a version without its commit" "only one of" 's/^VERSION_COMMIT=.*/VERSION_COMMIT=/'
# Upstream can be asked for it, as GitHub gives out every fork's commits, and it is not in upstream's branch.
try "a commit that is not in upstream's default branch" "not in upstream's default branch" "s/^COMMIT=.*/COMMIT=$v19/"

echo "A machine without go on its PATH, as GitHub's Macs are"
mkdir -p "$t/go25/bin" "$t/go27/bin" "$t/none"; printf '#!/bin/sh\n' | tee "$t/go25/bin/go" >"$t/go27/bin/go"; chmod +x "$t"/go2?/bin/go
bare() { (unset "${!GOROOT_1_@}"; env "$@" "$BASH" -c '. "$1/lib.sh"; base=$PATH; PATH=$2; go_settings; go=$(command -v go); PATH=$base; echo "$go"' lib "$c" "$t/none"); } # a runner may have such variables of its own
says "the oldest of its Go folders is used" "$t/go25/bin/go" bare GOROOT_1_27_ARM64="$t/go27" GOROOT_1_25_ARM64="$t/go25"

echo "Starting the finished programs"
made() { # <line of the program> <line of the VM's half>: archives for every machine, of programs made of shell
    rm -rf "$t/made"; mkdir -p "$t/made/in" "$t/made/files"
    printf '#!/bin/bash\n%s\n' "$1" >"$t/made/in/mutagen"; for a in linux_amd64 linux_arm64; do printf '#!/bin/bash\n%s\n' "$2" >"$t/made/in/$a"; done
    chmod 755 "$t"/made/in/*; tar -czf "$t/made/in/mutagen-agents.tar.gz" -C "$t/made/in" linux_amd64 linux_arm64
    for a in x86_64-unknown-linux-musl aarch64-unknown-linux-musl x86_64-apple-darwin aarch64-apple-darwin; do tar -czf "$t/made/files/cove-folder-0.19.0-cove1-$a.tar.gz" -C "$t/made/in" mutagen mutagen-agents.tar.gz; done
    (cd "$t/made/files" && for a in cove-folder-*; do sha256sum "$a" 2>/dev/null || shasum -a 256 "$a"; done >SHA256SUMS); made=$( (sha256sum "$t/made/files/SHA256SUMS" 2>/dev/null || shasum -a 256 "$t/made/files/SHA256SUMS") | cut -d' ' -f1)
}
good='echo 0.19.0-cove1'
# It stops when it is told to, as the real one does: otherwise it still copies while start.sh cleans up.
sync='d=$MUTAGEN_DATA_DIRECTORY; case "$1 $2" in version*) echo 0.19.0-cove1 ;; "sync create") (for a in 1 2 3 4 5 6 7 8 9; do [ ! -f "$d/stop" ] || break; cp -n "$4"/* "$5"/; cp -n "$5"/* "$4"/; sleep 1; done; touch "$d/stopped") >/dev/null 2>&1 & ;; "daemon stop") touch "$d/stop"; for a in 1 2 3 4 5 6 7 8 9; do [ ! -f "$d/stopped" ] || break; sleep 1; done ;; esac'
made "$sync" "$good"; says "programs that start" "keeps two folders the same" "$c/start.sh" "$t/made/files" "$made"
refuses "other files than were built" "not the files that were built" "$c/start.sh" "$t/made/files" "${made//[0-9]/a}"
made 'echo "panic: executable built with without correct tag" >&2; exit 2' "$good"; refuses "a program that does not start" "does not start: panic" "$c/start.sh" "$t/made/files" "$made"
made 'echo 0.18.0' "$good"; refuses "a program of another version" "does not say it is 0.19.0-cove1" "$c/start.sh" "$t/made/files" "$made"
made "$good; exit 0" "$good"; sed 's/n < 60/n < 1/' "$c/start.sh" >"$c/start-short.sh"; chmod 755 "$c/start-short.sh"; refuses "a program that keeps nothing the same" "does not keep two folders the same" "$c/start-short.sh" "$t/made/files" "$made"; rm "$c/start-short.sh"
if [ "$(uname -s)" = Linux ]; then made "$sync" 'exit 1'; refuses "a VM's half that does not start" "the VM's half for linux_" "$c/start.sh" "$t/made/files" "$made"; fi

echo "The release"
says "the version that was merged" "name=cove-v0.19.0-cove1" "$c/release.sh" plan
says "   at the commit that was merged, wherever the tag is now" "commit=$v19" "$c/release.sh" plan
for what in 'v0.19.0;touch pwned' '$(touch pwned)' '`touch pwned`' '--upload-pack=touch pwned' 'v9.9.9$(touch${IFS}pwned)' $'v0.19.0\ngo=true' v0.19.0; do
    refuses "by hand, not a commit: $(printf %q "$what")" "not a commit" "$c/release.sh" plan "$what"
done
refuses "a commit that is not on our master" "not a commit of our master" "$c/release.sh" plan "$v19"
head=$(git -C "$work" rev-parse HEAD); at=$(pinned master COMMIT)
says "a commit of our master" "commit=$at" "$c/release.sh" plan "$head"
says "   named after upstream's commit" "name=cove-v0.19.0-cove1-${at:0:12}" "$c/release.sh" plan "$head"
refuses "a version whose version.go says another" "name different versions" "$c/source.sh" "$v19" "$t/s1" v0.20.0
python3 -I "$here/selftest.py" archives "$here/check.sh" "$t" "0.19.0-cove1" || failed=1
f=$t/release; sum=$(sha256sum "$f/SHA256SUMS" | cut -d' ' -f1); other=${sum//[0-9]/a}
runs "good files of two equal builds" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"
refuses "two builds with different bytes" "different bytes" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$other"
refuses "a build without a checksum" "gave no checksum" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "" ""
refuses "other files than were built" "not the files" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$other" "$other"
refuses "files of another version" "of another version" "$c/release.sh" check "$f" cove-v0.20.0-cove1 "$sum" "$sum"
echo x >"$f/extra"; refuses "one file more" "does not name every file" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"; rm "$f/extra"
cp "$f/cove-folder-0.19.0-cove1-aarch64-apple-darwin.tar.gz" "$t/keep"; echo x >>"$f/cove-folder-0.19.0-cove1-aarch64-apple-darwin.tar.gz"
refuses "one file exchanged" "not the one that was built" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"
mv "$t/keep" "$f/cove-folder-0.19.0-cove1-aarch64-apple-darwin.tar.gz"
before=$(ours rev-parse master); git clone -q "$t/fork.git" "$t/later"
later() { mkdir -p "$(dirname "$t/later/$1")"; echo x >"$t/later/$1"; git -C "$t/later" add -A; git -C "$t/later" commit -q -m later; ours fetch -q "$t/later" master:master; } # past the hook, as a merge is
later notes; runs "master went on, but its workflows did not change" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"
later .github/workflows/new.yml; refuses "a workflow changed on master while the release waited" "run Release again" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"
ours update-ref refs/heads/master "$before"
none() { same "   and there is no tag" "$(ours tag)" ""; }
touch "$t/no-upload"; refuses "GitHub takes no files" "upload failed" "$c/release.sh" publish "$f" cove-v0.19.0-cove1 "$v19"; none; rm "$t/no-upload"
touch "$t/half"; refuses "GitHub has not all files" "stays a draft" "$c/release.sh" publish "$f" cove-v0.19.0-cove1 "$v19"; none; rm "$t/half"
runs "the next run throws that draft away and publishes" "$c/release.sh" publish "$f" cove-v0.19.0-cove1 "$v19"
refuses "a second release of the same version" "never replaced" "$c/release.sh" publish "$f" cove-v0.19.0-cove1 "$v19"
refuses "   also at the check before it" "never replaced" "$c/release.sh" check "$f" cove-v0.19.0-cove1 "$sum" "$sum"
says "   and the next run has nothing to do" "go=false" "$c/release.sh" plan
same "   there is one tag, with a name of ours" "$(ours tag)" cove-v0.19.0-cove1
same "   and it was the last thing done" "$(grep "^release" "$t/gh.log" | tail -1)" "release edit cove-v0.19.0-cove1 --draft=false"

echo "A run that is not green"
not_green() { : >"$GITHUB_STEP_SUMMARY"; COMMIT_TRIED=$third RESULTS="find=success test=failure build=success propose=skipped" "$c/takeover.sh" summary newest; cat "$GITHUB_STEP_SUMMARY"; }
says "its summary names the commit" "$third" not_green
says "   and which job it was" "| test | failure |" not_green
says "   and that the branch does not show it" "it still holds an older commit" not_green
cancelled() { : >"$GITHUB_STEP_SUMMARY"; RESULTS="find=success test=$1 build=cancelled propose=skipped" "$c/takeover.sh" summary newest; cat "$GITHUB_STEP_SUMMARY"; }
says "a job that only was cancelled: start it again" "Start the run again" cancelled success
says "   but with a red one beside it, it is red" "## Red" cancelled failure
pushed() { : >"$GITHUB_STEP_SUMMARY"; COMMIT_TRIED=$third RESULTS="find=success test=success build=success weak-spots=failure propose=success" "$c/takeover.sh" summary newest; cat "$GITHUB_STEP_SUMMARY"; }
says "only the weak spots' job was red: the branch has the commit" "has this commit" pushed
says "   and that job is named" "| weak-spots | failure |" pushed
refuses "results with something else in them" "something else" env RESULTS='test=$(touch pwned)' "$c/takeover.sh" summary newest

echo "Known weak spots"
cat >"$t/bin/govulncheck" <<TOOL
#!/bin/sh
cat "$t/answer"
[ ! -e "$t/no-answer" ] || { echo "no::answer from the database" >&2; exit 1; } # the real one fails in the middle too
TOOL
chmod +x "$t/bin/govulncheck"
hit() { printf '{"finding": {"osv": "%s", "fixed_version": "%s", "trace": [{"module": "%s", "version": "v1.0.0"%s}]}}\n' "$1" "${2-v1.2.3}" "${3-example.org/a}" "${4-, \"function\": \"F\"}"; }
spots() { # the tool's hits come from stdin
    { echo '{"config": {"scan_level": "symbol"}}'; cat; } >"$t/answer"
    seen
}
seen() { rm -rf "$t/spots"; : >"$t/summary"; COVE_GOVULNCHECK=$t/bin/govulncheck "$c/weak-spots.sh" "$first" "$t/spots" >"$t/spots.log" 2>&1 || return 1; cat "$t/summary"; }
lacks() { if grep -qF -- "$2" "$t/out"; then bad "$1"; else ok "$1"; fi; } # what the case before it printed
: >"$t/hits"; says "our own list can be read" "None new." spots <"$t/hits"
printf '# ours\nGO-2020-0001 a reason\nGO-2020-0002 another\n' >"$c/known-weak-spots"
{ hit GO-2020-0001; hit GO-2020-0002; } >"$t/both"
says "only known ones" "None new." spots <"$t/both"
lacks "   and none is gone" "gone"
{ cat "$t/both"; hit GO-2020-0003 v1.2.3 example.org/new; } >"$t/hits"
says "a new one: its id, link, library and fixed version" '| [GO-2020-0003](https://pkg.go.dev/vuln/GO-2020-0003) | `example.org/new` | v1.2.3 |' spots <"$t/hits"
lacks "   and it does not say there is none" "None new"
lacks "   and the known ones are not in the table" "[GO-2020-0001]"
{ cat "$t/both"; hit GO-2020-0004 v1.2.3 example.org/a ''; } >"$t/hits"
says "one in a module, that our programs don't reach" "None new." spots <"$t/hits"
hit GO-2020-0001 >"$t/hits"; says "a known one is gone" "gone here: GO-2020-0002." spots <"$t/hits"
{ cat "$t/both"; hit 'GO-2020-0005<img src=x>'; } >"$t/hits"
says "an id with markup in it" "has no Go id" spots <"$t/hits"
lacks "   does not reach the summary" "<img"
lacks "   and it does not say there is none" "None new"
{ cat "$t/both"; hit GO-2020-0006 'v1.2.3<img src=x>' 'example.org/<img src=x>'; } >"$t/hits"
says "a library and a version with markup in them" "| see the link | see the link |" spots <"$t/hits"
lacks "   do not reach the summary" "<img"
touch "$t/no-answer"; says "the tool fails" "could not be checked" spots <"$t/both"; rm "$t/no-answer"
lacks "   and it does not say there is none" "None new"
cp "$t/spots.log" "$t/out"; lacks "   and the log has no sign that a runner takes for a command" "no::answer"
: >"$t/answer"; says "the tool says nothing" "could not be checked" seen
echo 'GO-2020-0001' >"$c/known-weak-spots"; says "a line of our list without a reason" "could not be checked" spots <"$t/both"

echo "The workflows"
if [ -d "$here/../.github/workflows" ]; then python3 "$here/selftest.py" workflows "$here/../.github/workflows" || failed=1; fi
same "no name or input ever ran" "$(find "$t" "$here" -name pwned)" ""
[ $failed = 0 ] || { echo "something is wrong"; exit 1; }
echo "all good"
