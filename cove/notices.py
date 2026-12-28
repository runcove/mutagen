# SPDX-License-Identifier: MIT
"""notices.py <source> <program>...: the licence texts of everything in the programs, or an error naming what has none.

The programs say themselves what is in them (`go version -m`), so the list cannot miss a dependency.
"""
import json, pathlib, re, subprocess, sys

source, programs = pathlib.Path(sys.argv[1]), sys.argv[2:]
WANTED = re.compile(r"^(LICEN[SC]E|COPYING|NOTICE|PATENTS)", re.I)
# What may ship with cove. Another licence stops the build until a person has read it.
KNOWN = {
    "MIT": "Permission is hereby granted, free of charge",
    "BSD": "Redistribution and use in source and binary forms",
    "Apache-2.0": "Apache License",
    "ISC": "Permission to use, copy, modify, and distribute this software for any purpose with or without fee is hereby granted",
    "CC0-1.0": "CC0 1.0 Universal",
}
REFUSED = ("Server Side Public License", "GNU GENERAL PUBLIC LICENSE", "GNU AFFERO", "GNU LESSER")


def go(*args):
    return subprocess.run(["go", *args], cwd=source, check=True, capture_output=True, text=True).stdout


def texts(folder, name, inside=""):
    found = sorted(p for p in folder.iterdir() if p.is_file() and WANTED.match(p.name))
    whole = [(inside + p.name, p.read_text(encoding="utf-8", errors="replace").strip()) for p in found]
    licence = "\n".join(t for n, t in whole if not n.removeprefix(inside).upper().startswith(("NOTICE", "PATENTS")))
    licence = " ".join(licence.replace("and/or", "and").split())
    if any(r.lower() in licence.lower() for r in REFUSED):
        sys.exit(f"notices: {name} is under a licence that may not ship")
    if not any(k in licence for k in KNOWN.values()):
        sys.exit(f"notices: no licence text cove knows for {name} in {folder}")
    return whole


contents = [pathlib.Path(p).read_bytes() for p in programs]
modules = set()
for program in programs:
    for line in go("version", "-m", str(pathlib.Path(program).resolve())).splitlines():
        part = line.split()
        if part and part[0] == "=>":
            sys.exit(f"notices: {program} has a replaced module: {line.strip()}")
        if part and part[0] == "dep":
            modules.add((part[1], part[2]))
if not modules:
    sys.exit("notices: the programs name no modules")

# Mutagen's own text: its LICENSE speaks of the SSPL folder, which is not in this build, so only the MIT part is quoted.
own = (source / "LICENSE").read_text()
mit = own[own.index("\nMIT License\n"):].strip()
if "Server Side" in mit:
    sys.exit("notices: Mutagen's LICENSE is laid out differently now: read it")
out = [("Mutagen, built for cove (https://github.com/mutagen-io/mutagen)", [("LICENSE", mit)])]
goroot = pathlib.Path(go("env", "GOROOT").strip())
out.append(("Go and its standard library (https://go.dev)", texts(goroot, "Go")))
for name, version in sorted(modules):
    where = json.loads(go("mod", "download", "-json", f"{name}@{version}"))["Dir"]
    parts = texts(pathlib.Path(where), name)
    # A folder inside a module can have a licence of its own. The programs name each source file in them, so they say which folders count.
    for folder in sorted({p.parent for p in pathlib.Path(where).glob("*/**/*") if WANTED.match(p.name) and p.suffix != ".go"}):
        inside = folder.relative_to(where).as_posix() + "/"
        if any(f"{name}@{version}/{inside}".encode() in c for c in contents):
            parts += texts(folder, f"{name}/{inside}", inside)
    out.append((f"{name} {version}", parts))

for title, parts in out:
    print("=" * 78, title, "=" * 78, sep="\n")
    for name, text in parts:
        print(f"\n--- {name}\n\n{text}\n")
