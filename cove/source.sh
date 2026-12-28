#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# source.sh <upstream commit> <new directory> [<upstream version>]: Mutagen at that commit as we build it, and prints the version name.
# What differs from upstream: the folder `sspl/` is gone, the version has our tag, the files that `replaced` names are ours, and our
# tests are beside theirs.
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

# In these files upstream says that a method is only in its SSPL part. Ours have it, and take their place. Each was read as it is at
# the sum in `replaced`: what upstream changes there since, a person reads before ours go in.
while read -r sum f; do
    [ -f "$f" ] && [ "$(sha256 "$f")" = "$sum" ] || die "upstream changed or removed a file that ours takes the place of: $f"
    [ -f "$here/overlay/$f" ] || die "there is no file of ours for $f"
    rm "$f"
done <"$here/replaced"
while IFS= read -r f; do
    [ ! -e "$f" ] || die "upstream has a file of its own where one of ours goes: $f"
    mkdir -p "$(dirname "$f")"; cp "$here/overlay/$f" "$f"
done < <(cd "$here/overlay" && find . -type f)
