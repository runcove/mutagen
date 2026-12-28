#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check.sh [--all] <archive>...: looks at finished archives, as they are published. Needs no Go and starts no program.
#  - each holds exactly the program, the VM's half for both CPUs and the licence texts;
#  - no program contains anything of upstream's `sspl/` folder or was built with one of its tags;
#  - each program has the one build tag it needs to start at all, and no other;
#  - each program is for the system the archive's name says, and one for a Mac can watch files (FSEvents);
#  - THIRD-PARTY-NOTICES names Mutagen, Go and every module that is in a program.
# What is under the SSPL is known by where its code comes from, Mutagen's `sspl/` folder, and by the tag it needs. Not by the names of the
# libraries for Zstandard and XXH128: they are free, that folder uses them too, and so do we.
# --all: these are the archives of one version for all four kinds of laptop, with the same VM's half in each.
set -euo pipefail
exec python3 -I - "$@" <<'PY'
import gzip, hashlib, io, os, re, sys, tarfile

TARGETS = {
    "x86_64-apple-darwin": ("darwin", "amd64"),
    "aarch64-apple-darwin": ("darwin", "arm64"),
    "x86_64-unknown-linux-musl": ("linux", "amd64"),
    "aarch64-unknown-linux-musl": ("linux", "arm64"),
}
TAGS = {b"mutagen": b"mutagencli", b"mutagen-agent": b"mutagenagent"}
NAME = re.compile(r"cove-folder-([0-9]+\.[0-9]+\.[0-9]+-cove[0-9]+(?:-[0-9a-f]{12})?)-(.+)\.tar\.gz")
args = sys.argv[1:]
archives = [a for a in args if a != "--all"]
if not archives:
    sys.exit("usage: check.sh [--all] <archive>...")
bad = []


def members(data, name, want):
    files = {}
    with tarfile.open(fileobj=io.BytesIO(gzip.decompress(data))) as t:
        for m in t:
            if not m.isreg() or m.name in files:
                bad.append(f"{name}: {m.name!r} is not one plain file")
                continue
            files[m.name] = t.extractfile(m).read()
    if set(files) != want:
        bad.append(f"{name}: holds {sorted(files)}, not {sorted(want)}")
    return files


def program(data, name, notices, system, cpu, main):
    # Without these the searches below would find nothing in any file.
    if b"github.com/mutagen-io/mutagen/pkg/" not in data or b"path\tgithub.com/mutagen-io/mutagen/cmd/" + main + b"\n" not in data:
        bad.append(f"{name}: is not a program of Mutagen with its build information")
        return
    if b"mutagen-io/mutagen/sspl" in data:
        bad.append(f"{name}: has code of the SSPL folder in it")
    if re.search(rb"build\t-tags=[^\n]*mutagen(sspl|fanotify)", data):
        bad.append(f"{name}: is built with an SSPL tag")
    if set(re.findall(rb"build\t-tags=([^\n]*)\n", data)) != {TAGS[main]}:  # Go writes these lines more than once
        bad.append(f"{name}: is not built with the tag {TAGS[main].decode()} alone, so it would not start or is another program")
    for key, value in ((b"GOOS", system), (b"GOARCH", cpu)):
        if b"build\t" + key + b"=" + value.encode() + b"\n" not in data:
            bad.append(f"{name}: is not built for {system} on {cpu}")
            break
    modules = set(re.findall(rb"\ndep\t([!-~]+)\t([!-~]+)", data))
    if not modules:
        bad.append(f"{name}: names no modules")
    if system == "darwin" and (b"github.com/fsnotify/fsevents" not in {m for m, _ in modules} or b"build\tCGO_ENABLED=1\n" not in data):
        bad.append(f"{name}: cannot watch files on a Mac (built without FSEvents)")
    for module, version in sorted(modules):
        if f"{module.decode()} {version.decode()}" not in notices:
            bad.append(f"{name}: no licence text for {module.decode()} {version.decode()}")
    # xxHash is a folder with a licence of its own inside another module.
    inside = "zstd/internal/xxhash/"
    if b"github.com/klauspost/compress/" + inside[:-1].encode() in data and not any(f"--- {inside}LICENSE" in n for n in notices):
        bad.append(f"{name}: no licence text for {inside} in github.com/klauspost/compress")


seen, versions, halves = [], set(), set()
for path in archives:
    name, data = os.path.basename(path), open(path, "rb").read()
    named = NAME.fullmatch(name)
    if not named or named[2] not in TARGETS:
        bad.append(f"{name!r}: is not a name of ours")
        continue
    versions.add(named[1]); seen.append(named[2])
    files = members(data, name, {"mutagen", "mutagen-agents.tar.gz", "THIRD-PARTY-NOTICES"})
    text = files.get("THIRD-PARTY-NOTICES", b"").decode()
    notices = {part.strip() for part in re.split(r"^={20,}$", text, flags=re.M)}
    for title in ("Mutagen, built for cove (", "Go and its standard library ("):
        if not any(n.startswith(title) for n in notices):
            bad.append(f"{name}: no licence text for {title[:-2]}")
    if "Server Side Public License" in text:
        bad.append(f"{name}: quotes the SSPL as a licence of this file")
    program(files.get("mutagen", b""), f"{name}: mutagen", notices, *TARGETS[named[2]], b"mutagen")
    half = files.get("mutagen-agents.tar.gz")
    if half is not None:
        halves.add(hashlib.sha256(half).digest())
        for agent, content in members(half, f"{name}: the VM's half", {"linux_amd64", "linux_arm64"}).items():
            program(content, f"{name}: {agent}", notices, *agent.split("_", 1), b"mutagen-agent")
if "--all" in args and (sorted(seen) != sorted(TARGETS) or len(versions) != 1 or len(halves) != 1):
    bad.append("not one version for all four kinds of laptop with the same VM's half")
for line in bad:
    print(f"check: {line}", file=sys.stderr)
if bad:
    sys.exit(1)
print(f"ok: {len(archives)} archive(s) hold what they should, and nothing under the SSPL")
PY
