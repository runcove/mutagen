#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# source.sh <upstream commit> <new directory> [<upstream version>]: Mutagen at that commit as we build it, and prints the version name.
# What differs from upstream: the folder `sspl/` is gone, the version has our tag, the library in `raised` is newer, the files that
# `replaced` names are ours, and our tests are beside theirs.
# The commit's hash decides what is accepted, wherever it is fetched from.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# = 2 ] || [ $# = 3 ] || die "usage: source.sh <commit> <new directory> [<version>]"
commit=$1 dir=$2 release=${3:-}
is_commit "$commit" || die "not a commit of 40 digits"
[ -z "$release" ] || is_version "$release" || die "not a version like v1.2.3"
[ ! -e "$dir" ] || die "the directory exists"

mkdir -p "$dir"; cd "$dir"
plain_git init -q .
plain_git fetch -q --no-tags --depth 1 "$UPSTREAM" "$commit" || die "cannot fetch $commit"
[ "$(git rev-parse FETCH_HEAD)" = "$commit" ] || die "got another commit than $commit"
plain_git -c core.symlinks=true checkout -q --detach "$commit"

# No links: nothing below may read or write through one. (Upstream has one, between two texts.)
find . -path ./.git -prune -o -type l -exec rm {} +
# Go leaves this code out unless it is asked for by a tag. Without the folder it cannot be asked for.
rm -rf sspl .github
[ -f pkg/mutagen/version.go ] || die "upstream has no pkg/mutagen/version.go any more"

if [ -n "$release" ]; then tag=cove$BUILD; else tag=cove$BUILD-${commit:0:12}; fi
python3 -I - "$tag" "$release" <<'PY'
import re, sys
tag, release = sys.argv[1:]
path = "pkg/mutagen/version.go"
text = open(path, encoding="utf-8").read()
line = re.compile(r'^\tVersionTag = "[^"\n]*"$', re.M)
if len(line.findall(text)) != 1:
    sys.exit("source.sh: our one changed line does not fit upstream's version.go any more")
numbers = []
for name in ("Major", "Minor", "Patch"):
    found = re.findall(rf"^\tVersion{name} = ([0-9]{{1,6}})$", text, re.M)
    if len(found) != 1:
        sys.exit("source.sh: upstream's version.go names its version in another way now")
    numbers.append(found[0])
version = ".".join(numbers)
if release and release != "v" + version:
    sys.exit("source.sh: upstream's tag and its version.go name different versions")
open(path, "w", encoding="utf-8").write(line.sub(f'\tVersionTag = "{tag}"', text))
print(f"{version}-{tag}")
PY

# One library in a newer version than upstream's go.mod names, because upstream's has a known weak spot. `raised` has the two lines that
# go.sum gets for it; Go and sums.sh compare them as they do all others. If `raised` is empty, nothing is raised.
modules() { (go_settings; go list -m -f '{{.Path}} {{.Version}}{{with .Replace}} => {{.Path}} {{.Version}}{{end}}' all); }
if [ -s "$here/raised" ]; then
    before=$(modules) || die "cannot list upstream's modules"
    change=$(python3 -I - "$here/raised" <<'PY'
import re, sys
ours = open(sys.argv[1], encoding="utf-8").read()
h1 = r"h1:[A-Za-z0-9+/]{43}="
form = re.fullmatch(rf"([a-z0-9./-]+) (v[0-9]+\.[0-9]+\.[0-9]+) {h1}\n\1 \2/go\.mod {h1}\n", ours)
if not form:
    sys.exit("source.sh: raised does not hold the two lines of go.sum for one module")
module, new = form.groups()
mod, sums = (open(path, encoding="utf-8").read() for path in ("go.mod", "go.sum"))
old = re.findall(rf"^\t{re.escape(module)} (v[0-9]+\.[0-9]+\.[0-9]+)$", mod, re.M)
if len(old) != 1:
    sys.exit(f"source.sh: upstream's go.mod does not name {module} as it did: is raised still needed?")
old = old[0]
if [int(n) for n in old[1:].split(".")] >= [int(n) for n in new[1:].split(".")]:
    sys.exit(f"source.sh: upstream has {module} in the same or a newer version than raised now: empty cove/raised")
theirs = re.compile(rf"^{re.escape(module)} {re.escape(old)}(?:/go\.mod)? {h1}\n", re.M)
if len(theirs.findall(sums)) != 2:
    sys.exit(f"source.sh: upstream's go.sum does not have the two lines for {module}")
open("go.mod", "w", encoding="utf-8").write(mod.replace(f"\t{module} {old}\n", f"\t{module} {new}\n"))
open("go.sum", "w", encoding="utf-8").write(theirs.sub("", theirs.sub(lambda _: ours, sums, count=1)))
print(module, old, new)
PY
    ) || exit 1
    read -r module old new <<<"$change"
    after=$(modules) || die "Go does not take $module $new: a sum in raised is wrong, or another module would have to be raised too"
    grep -qxF "$module $new" <<<"$after" || die "Go takes another version than $module $new"
    [ "$(grep -vxF "$module $old" <<<"$before")" = "$(grep -vxF "$module $new" <<<"$after")" ] || die "with $module $new another module changes too"
fi

# In these files upstream says that a method is only in its SSPL part. Ours have it, and take their place. Each was read as it is at
# the sum in `replaced`: what upstream changes there since, a person reads before ours go in.
while read -r sum f; do
    if [ ! -f "$f" ] || [ "$(sha256 "$f")" != "$sum" ]; then die "upstream changed or removed a file that ours takes the place of: $f"; fi
    [ -f "$here/overlay/$f" ] || die "there is no file of ours for $f"
    rm "$f"
done <"$here/replaced"
while IFS= read -r f; do
    [ ! -e "$f" ] || die "upstream has a file of its own where one of ours goes: $f"
    mkdir -p "$(dirname "$f")"; cp "$here/overlay/$f" "$f"
done < <(cd "$here/overlay" && find . -type f)
