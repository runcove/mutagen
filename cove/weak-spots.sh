#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# weak-spots.sh <upstream commit> <new directory> [<version>]: which publicly known weak spots can our programs reach at that commit?
# Writes into the run's summary what is new against known-weak-spots, and what is gone. Go's govulncheck reads the code; nothing of
# upstream's runs. A hit never ends red: a person decides. Nor does a check that failed: the summary says so, and never "none".
# The tool's answer has text from outside. Only ids, module names and versions of the right form come out of here.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
if [ $# -lt 2 ] || [ $# -gt 3 ] || ! is_commit "$1"; then die "usage: weak-spots.sh <commit> <new directory> [<version>]"; fi
# One version, and Go compares it with its checksum database.
tool=golang.org/x/vuln/cmd/govulncheck@v1.11.0

text=
finish() {
    [ -n "$text" ] || text="**They could not be checked.** That says nothing about whether there are new ones. The job's log has the reason; run the job again."
    {
        echo "## Known weak spots"
        echo
        echo "In what our programs can reach at upstream's commit \`$commit\`."
        echo
        echo "$text"
    } >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"
    exit 0
}
commit=$1
trap finish EXIT

"$here/source.sh" "$@"
cd "$2"
go_settings
# The tool asks Go for its version in a way that skips GOTOOLCHAIN. So the Go in pin is the one on the PATH.
GOROOT=$(go env GOROOT)
export GOROOT GOTOOLCHAIN=local PATH="$GOROOT/bin:$PATH" CGO_ENABLED=0
if [ -z "${COVE_GOVULNCHECK:-}" ]; then # the tests name a made-up one
    GOBIN=$PWD.bin go install "$tool"
    COVE_GOVULNCHECK=$PWD.bin/govulncheck
fi

text=$(python3 -I - "$COVE_GOVULNCHECK" "$here/known-weak-spots" <<'PY'
import json, os, re, subprocess, sys

tool, path = sys.argv[1:]
known = set()
for line in open(path, encoding="utf-8"):
    if not line.startswith("#"):
        entry = re.fullmatch(r"(GO-[0-9]{4}-[0-9]+) \S.*\n?", line)
        if not entry:
            sys.exit("weak-spots.sh: known-weak-spots has a line that is not an id and a reason")
        known.add(entry[1])


def answers(package, tag, system, cpu):
    run = subprocess.run([tool, "-format", "json", "-tags", tag, f"./cmd/{package}"], env=os.environ | {"GOOS": system, "GOARCH": cpu}, capture_output=True, text=True, timeout=300)
    if run.returncode:
        # For the log, without the signs that a runner would take for a command.
        print(re.sub(r"[^A-Za-z0-9 ./_\n-]", " ", run.stderr[:3000]), file=sys.stderr)
        sys.exit(f"weak-spots.sh: govulncheck failed for {package} on {system} {cpu}")
    decoder, at, found = json.JSONDecoder(), 0, []
    while run.stdout[at:].strip():
        at += len(run.stdout[at:]) - len(run.stdout[at:].lstrip())
        message, at = decoder.raw_decode(run.stdout, at)
        found.append(message)
    if not any(m.get("config", {}).get("scan_level") == "symbol" for m in found):
        sys.exit("weak-spots.sh: govulncheck gave no answer")
    return found


# The programs of build.sh, with its tags. For a Mac without the C part, which only a Mac can read.
hits, odd = {}, 0
for program in (("mutagen", "mutagencli", "linux"), ("mutagen", "mutagencli", "darwin"), ("mutagen-agent", "mutagenagent", "linux")):
    for cpu in ("amd64", "arm64"):
        for message in answers(*program, cpu):
            hit = message.get("finding")
            # Without a function it is only somewhere in a module, and our programs don't reach it.
            if not hit or not hit["trace"][0].get("function"):
                continue
            name, module, fixed = hit["osv"], hit["trace"][0]["module"], hit.get("fixed_version", "")
            if not re.fullmatch(r"GO-[0-9]{4}-[0-9]+", name):
                odd += 1
                continue
            module = f"`{module}`" if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._/-]{0,99}", module) else "see the link"
            if fixed:
                fixed = fixed if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]{1,50})?(\+incompatible)?", fixed) else "see the link"
            hits[name] = f"| [{name}](https://pkg.go.dev/vuln/{name}) | {module} | {fixed or 'not yet'} |"

new, gone = sorted(set(hits) - known), sorted(known - set(hits))
if new:
    print("**New, and not in `cove/known-weak-spots`:**\n\n| Id | Library | Fixed in |\n|---|---|---|")
    print("\n".join(hits[name] for name in new))
if odd:
    print("\n**The tool also named something that has no Go id.** It is not shown here: run govulncheck by hand.")
if not new and not odd:
    print("None new.")
if gone:
    print("\nKnown ones that are gone here: " + ", ".join(gone) + ". If they are gone from everything we publish, take them out of `cove/known-weak-spots`.")
PY
)
