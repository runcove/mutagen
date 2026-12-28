# SPDX-License-Identifier: MIT
"""Called by selftest.sh. `archives`: check.sh refuses each bad archive and says why. `workflows`: who may do what."""
import gzip, hashlib, io, os, re, subprocess, sys, tarfile

failed = 0


def report(what, good, why=""):
    global failed
    print(("ok   " if good else "FAIL ") + what + ("" if good else f": {why}"))
    failed |= not good


def archives(checker, t, version):
    def tag(main):
        return b"build\t-tags=" + {b"mutagen": b"mutagencli", b"mutagen-agent": b"mutagenagent"}[main] + b"\n"

    def program(main, system, cpu, more=b"", cgo=False):
        watch = b"dep\tgithub.com/fsnotify/fsevents\tv0.2.0\th1:x\n" if cgo else b""
        return (b"\x00github.com/mutagen-io/mutagen/pkg/x\x00path\tgithub.com/mutagen-io/mutagen/cmd/" + main + b"\nmod\tm\t(devel)\ndep\texample.org/a\tv1.2.3\th1:x\n" + watch
                + b"build\t-trimpath=true\nbuild\tCGO_ENABLED=" + (b"1" if cgo else b"0") + b"\nbuild\tGOARCH=" + cpu + b"\nbuild\tGOOS=" + system + b"\n" + tag(main) * 2 + more)  # real programs have them twice

    rule = "=" * 78
    parts = ["Mutagen, built for cove (u)", "MIT", "Go and its standard library (u)", "BSD", "example.org/a v1.2.3", "MIT", "github.com/fsnotify/fsevents v0.2.0", "BSD"]
    notices = "".join(f"{rule}\n{a}\n{rule}\n{b}\n" for a, b in zip(parts[::2], parts[1::2])).encode()

    def pack(files):
        b = io.BytesIO()
        with tarfile.open(fileobj=b, mode="w") as a:
            for name, data in files:
                i = tarfile.TarInfo(name)
                i.size = len(data)
                a.addfile(i, io.BytesIO(data))
        return gzip.compress(b.getvalue(), mtime=0)

    mac = program(b"mutagen", b"darwin", b"arm64", cgo=True)
    amd, arm = (program(b"mutagen-agent", b"linux", c) for c in (b"amd64", b"arm64"))

    def archive(program=mac, amd=amd, arm=arm, notices=notices, more=()):
        return pack([("mutagen", program), ("mutagen-agents.tar.gz", pack([("linux_amd64", amd), ("linux_arm64", arm)])), ("THIRD-PARTY-NOTICES", notices), *more])

    os.mkdir(f"{t}/archives")
    name = f"cove-folder-{version}-aarch64-apple-darwin.tar.gz"

    def expect(what, data, why, *flags, name=name):
        with open(f"{t}/archives/{name}", "wb") as f:
            f.write(data)
        got = subprocess.run(["bash", checker, *flags, f"{t}/archives/{name}"], capture_output=True, text=True)
        good = got.returncode == 0 if why is None else got.returncode == 1 and why in got.stderr
        report("archive: " + what, good, f"{got.returncode} {got.stderr}")

    expect("a good one", archive(), None)
    for where, p in (("program", mac), ("amd", amd), ("arm", arm)):
        expect(f"SSPL code in {where}", archive(**{where: p + b"github.com/mutagen-io/mutagen/sspl/pkg/y"}), "SSPL folder")
        expect(f"an SSPL tag in {where}", archive(**{where: p + b"build\t-tags=a,mutagensspl\n"}), "SSPL tag")
        expect(f"no tag in {where}", archive(**{where: p.replace(tag(b"mutagen" if where == "program" else b"mutagen-agent"), b"")}), "is not built with the tag")
        own, other = (b"mutagencli", b"mutagenagent") if where == "program" else (b"mutagenagent", b"mutagencli")
        expect(f"the other program's tag in {where}", archive(**{where: p.replace(b"-tags=" + own, b"-tags=" + other)}), "is not built with the tag")
        expect(f"one tag more in {where}", archive(**{where: re.sub(rb"(build\t-tags=[a-z]+)", rb"\1,other", p)}), "is not built with the tag")
    # Zstandard and XXH128 from the free libraries, with every licence text.
    free = mac + b"dep\tgithub.com/klauspost/compress\tv1.18.5\th1:x\ndep\tgithub.com/zeebo/xxh3\tv1.1.0\th1:x\n\x00github.com/klauspost/compress/zstd/internal/xxhash.Sum64\x00"
    module = f"{rule}\n%s\n{rule}\n\n--- LICENSE\n\nBSD\n"
    texts = notices + (module % "github.com/zeebo/xxh3 v1.1.0" + module % "github.com/klauspost/compress v1.18.5").encode()
    inside = b"\n--- zstd/internal/xxhash/LICENSE.txt\n\nMIT\n"
    expect("the free libraries are not the SSPL", archive(program=free, notices=texts + inside), None)
    expect("SSPL code beside the free libraries", archive(program=free + b"github.com/mutagen-io/mutagen/sspl/pkg/y", notices=texts + inside), "SSPL folder")
    expect("the free libraries without the text of xxHash inside", archive(program=free, notices=texts), "no licence text for zstd/internal/xxhash/")
    expect("another program", archive(program=b"#!/bin/sh"), "is not a program of Mutagen")
    expect("a program for another system", archive(program=program(b"mutagen", b"linux", b"arm64")), "is not built for darwin")
    expect("the VM's halves exchanged", archive(amd=arm, arm=amd), "is not built for linux on amd64")
    expect("a Mac program that cannot watch files", archive(program=program(b"mutagen", b"darwin", b"arm64")), "cannot watch files")
    expect("a module without its licence", archive(notices=notices.replace(b"v1.2.3", b"v1.2.4")), "no licence text for example.org/a v1.2.3")
    expect("no text of Mutagen's own", archive(notices=notices.replace(b"Mutagen, built", b"Something")), "no licence text for Mutagen")
    expect("one file more", archive(more=[("extra", b"x")]), "holds")
    expect("a name that is not ours", archive(), "not a name of ours", name="cove-folder-1-x.tar.gz")
    expect("one kind of laptop is not all", archive(), "not one version for all four", "--all")

    os.mkdir(f"{t}/release")
    sums = ""
    for target, system, cpu in (("aarch64-apple-darwin", b"darwin", b"arm64"), ("aarch64-unknown-linux-musl", b"linux", b"arm64"), ("x86_64-apple-darwin", b"darwin", b"amd64"), ("x86_64-unknown-linux-musl", b"linux", b"amd64")):
        data, file = archive(program=program(b"mutagen", system, cpu, cgo=system == b"darwin")), f"cove-folder-{version}-{target}.tar.gz"
        open(f"{t}/release/{file}", "wb").write(data)
        sums += f"{hashlib.sha256(data).hexdigest()}  {file}\n"
    open(f"{t}/release/SHA256SUMS", "w").write(sums)


# Every right any job has. Another one has to be written here too, where a reader sees it.
READ = {"contents": "read"}
# What cove-follow.yml may hand out to its jobs; none of them has all of it.
FOLLOW = {"contents": "write"}
RIGHTS = {
    "cove-test.yml": {"test": READ},
    "cove-build.yml": {"mac": READ, "pack": READ, "start": READ},
    "cove-scripts.yml": {"pin": READ | {"actions": "read"}, "scripts": READ},
    "cove-follow.yml": {"find": READ, "test": READ, "build": READ, "weak-spots": READ, "propose": {"contents": "write"}, "summary": READ},
    "cove-takeover.yml": {"newest": FOLLOW, "version": FOLLOW, "awake": {"actions": "write"}},
    "cove-release.yml": {"plan": READ, "test": READ, "first": READ, "second": READ, "publish": {"contents": "write", "id-token": "write", "attestations": "write"}},
}
# What must be green before a job that writes. Without an `if:` of its own, GitHub skips it when one is not.
BEFORE = {("cove-follow.yml", "propose"): {"find", "test", "build"}, ("cove-release.yml", "publish"): {"plan", "test", "first", "second"}}
TRIGGERS = {"cove-test.yml": {"workflow_call"}, "cove-build.yml": {"workflow_call"}, "cove-follow.yml": {"workflow_call"}, "cove-scripts.yml": {"pull_request", "push"}, "cove-takeover.yml": {"schedule", "workflow_dispatch"}, "cove-release.yml": {"push", "workflow_dispatch"}}


def workflows(folder):
    import yaml

    report("workflows: ours and none of upstream's", set(os.listdir(folder)) == set(RIGHTS), sorted(os.listdir(folder)))
    for file in sorted(set(RIGHTS) & set(os.listdir(folder))):
        text = open(f"{folder}/{file}").read()
        w = yaml.safe_load(text)
        problems = []
        if w.get("permissions") != {}:
            problems.append("permissions at the top are not {}")
        if set(w[True]) != TRIGGERS[file]:  # yaml reads `on` as true
            problems.append("other triggers")
        if {n: j.get("permissions") for n, j in w["jobs"].items()} != RIGHTS[file]:
            problems.append("a job has other rights than selftest.py says")
        if re.search(r"\bsecrets\b|cache", text):
            problems.append("a secret or a cache")
        if file == "cove-scripts.yml" and (w[True]["pull_request"] != {"branches": ["master"]} or any({"if", "name", "needs"} & set(j) for j in w["jobs"].values())):
            problems.append("a required check might not start, or has another name")
        if file == "cove-build.yml":
            start = w["jobs"]["start"]
            if start["needs"] != "pack" or start["if"] != "inputs.copy != 'second'" or "outputs" in start or any("upload" in str(s) for s in start["steps"]):
                problems.append("start does not start the finished files, or hands something on")
            if any("start.sh" in str(j) for n, j in w["jobs"].items() if n != "start"):
                problems.append("a job that makes files runs upstream's code")
        # `start` is left out for the second build only. So what is published is the first one's files, and those were started.
        copies = {n: j["with"]["copy"] for n, j in w["jobs"].items() if j.get("uses", "").endswith("/cove-build.yml")}
        if copies != {"cove-release.yml": {"first": "first", "second": "second"}, "cove-follow.yml": {"build": "only"}}.get(file, {}):
            problems.append("a build has another name, so its programs might not be started")
        if file == "cove-release.yml" and [s["with"]["name"] for s in w["jobs"]["publish"]["steps"] if "download-artifact" in s.get("uses", "")] != ["programs-first"]:
            problems.append("publish takes other files than those that were started")
        if file == "cove-build.yml" and w["jobs"]["start"].get("strategy", {}).get("matrix") != {"machine": ["macos-15", "ubuntu-24.04", "ubuntu-24.04-arm"]}:
            problems.append("the programs are not started on every kind of machine")
        for name, job in w["jobs"].items():
            if (file, name) in BEFORE and (set(job["needs"]) != BEFORE[file, name] or "if" in job):
                problems.append(f"{name} does not wait for everything")
            if "continue-on-error" in job:
                problems.append(f"{name} may fail unseen")
            if "uses" in job and not re.fullmatch(r"\./\.github/workflows/cove-(test|build|follow)\.yml", job["uses"]):
                problems.append(f"{name} uses a workflow from elsewhere")
            writes = "write" in (job.get("permissions") or {}).values()
            for step in job.get("steps", []):
                if "continue-on-error" in step:
                    problems.append(f"{name} has a step that may fail unseen")
                if "${{" in step.get("run", ""):
                    problems.append(f"{name} puts a value into a shell line")
                if "uses" in step and not re.fullmatch(r"actions/[a-z-]+@[0-9a-f]{40}", step["uses"]):
                    problems.append(f"{name} uses {step['uses']}, not pinned to a commit")
                if step.get("uses", "").startswith("actions/checkout@") and (file, name) != ("cove-follow.yml", "propose") and step.get("with", {}).get("persist-credentials") is not False:
                    problems.append(f"{name} leaves its token on the disk")
                if writes and re.search(r"cove/(source|test|build|sums|start|weak-spots)\.sh", step.get("run", "")):
                    problems.append(f"{name} can write and handles upstream's code")
        report(f"workflows: {file} has the rights it should and no other", not problems, "; ".join(problems))


{"archives": archives, "workflows": workflows}[sys.argv[1]](*sys.argv[2:])
sys.exit(failed)
