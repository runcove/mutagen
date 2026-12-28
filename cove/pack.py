# SPDX-License-Identifier: MIT
"""pack.py <archive> <name>=<file>...: a .tar.gz with those files, the same bytes each time. Programs first need their x bit."""
import gzip, os, sys, tarfile

with open(sys.argv[1], "xb") as raw, gzip.GzipFile("", "wb", 9, raw, mtime=0) as z, tarfile.open(fileobj=z, mode="w", format=tarfile.USTAR_FORMAT) as t:
    for pair in sys.argv[2:]:
        name, path = pair.split("=", 1)
        info = tarfile.TarInfo(name)
        info.size = os.path.getsize(path)
        info.mode = 0o755 if os.access(path, os.X_OK) else 0o644
        with open(path, "rb") as f:
            t.addfile(info, f)
