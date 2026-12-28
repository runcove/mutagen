# Mutagen, built without its SSPL part

[Mutagen](https://github.com/mutagen-io/mutagen) keeps a folder the same on two computers. Its code is MIT, but the programs its project publishes also contain code under the Server Side Public License (its folder `sspl/`). This repository follows Mutagen and publishes programs without that part, for [Cove](https://github.com/runcove/cove) and anybody else. It is not a project of Mutagen's makers.

## What differs from upstream

- **The folder `sspl/` is deleted** before the build.
- **The version name,** one line, for example `0.19.0-cove2`. (Under the name `dev` Mutagen keeps its files in other places; and the half in a VM is found by this name.)
- **Zstandard and XXH128 work.** Mutagen has these two faster methods only in its SSPL part. Here they come from free libraries, [`klauspost/compress`](https://github.com/klauspost/compress) and [`zeebo/xxh3`](https://github.com/zeebo/xxh3). Three small files of ours, in `cove/overlay/`, take the place of three of upstream's; `cove/replaced` names them. They were written from the libraries' documentation and Mutagen's MIT code, without a look into `sspl/`.
- **One library is newer** than upstream's `go.mod` says: `klauspost/compress` is v1.20.5 and not v1.18.5, because before v1.20.2 a broken Zstandard stream makes it panic ([GO-2026-6865](https://pkg.go.dev/vuln/GO-2026-6865)). DEFLATE comes from it too. `cove/raised` holds that version with its two checksums, as `go.sum` writes them. `source.sh` puts them in, and stops if any other module would change with it.

**The defaults are upstream's:** SHA-1 and DEFLATE, unless somebody asks for others: `mutagen sync create --hash xxh128 --compression zstandard …`. Mutagen compresses only what goes to another computer or a VM, not between two folders on one. XXH128 is not a cryptographic hash: it finds changes, but somebody can make two different files with the same sum on purpose, and Mutagen then takes them for the same.

A Zstandard stream may refer back 1 MB at most, and both sides work without threads of their own. So a session keeps a few MB, however long it runs, and a stream from the other side that asks for more is refused. If a stream ever makes the library panic, that ends its session with an error, and not the daemon.

Our own files are under the MIT licence, as Mutagen is ([`LICENSE`](../LICENSE)).

Ours are this folder, `.github/workflows/`, `.github/CODEOWNERS` and `.github/README.md`; upstream's own workflow is removed. The rest of the branch `master` is Mutagen's code as it was when this fork was made. **It is not kept up to date and nothing is built from it:** `cove/pin` names upstream's commit, and each build fetches exactly that one. So upstream's changes never have to be merged here, and its workflows never come here.

| | |
|---|---|
| `cove/pin` | upstream's commit and version, the Go toolchain, our build number |
| `cove/source.sh`, `sums.sh` | fetch that commit, change the version's line, raise one library, put our files in; compare its modules with Go's checksum database |
| `cove/raised` | the library that we take in a newer version than upstream, with its checksums |
| `cove/replaced` | the files of upstream's that ours take the place of, each with its checksum |
| `cove/test.sh`, `overlay/` | upstream's tests; our three files, and our tests of them and of what Cove relies on |
| `cove/build.sh`, `pack.py`, `notices.py` | the programs, the archives, the licence texts |
| `cove/check.sh` | looks at the finished files: nothing under the SSPL, every licence text there, Mac programs that can watch files, the build tag without which none starts |
| `cove/start.sh` | starts the finished programs, in a job of its own on Linux and on a Mac |
| `cove/weak-spots.sh`, `known-weak-spots` | asks Go's `govulncheck` for publicly known weak spots; those we know, and why each is acceptable |
| `cove/takeover.sh`, `release.sh` | follow upstream, publish |
| `cove/selftest.sh`, `selftest-real.sh` | tests of all these; the second one downloads and builds |

## Each day

The workflow *Follow upstream* looks for a new commit on upstream's default branch and for a new version. It runs the tests, builds and checks every file, and starts the programs. If all is green, it pushes a branch that changes `cove/pin` only: `follow-upstream-newest` or `follow-upstream-version`. If not, the run is red, its summary says for which commit and what failed, and the branch stays as it was. **It opens no pull request and never changes `master`: persons do both.**

**To open the pull request:** the green run's summary has a link with title and text filled in, and the same as a command. When a later run moves the branch on, an open pull request moves with it, but its checks don't start, because GitHub starts none for a workflow's push: close it and open it again.

**Known weak spots:** the same summary says which publicly known weak spots our programs can reach at that commit and `cove/known-weak-spots` does not name yet. A new one turns nothing red and stops no proposal: whoever opens the pull request shows it to the security reviewer. If it is acceptable, add its id and the reason to that file, in a pull request of its own. Ids that are gone are named too, so that they can be taken out. *Could not be checked* means just that, and not that there are none: run the job again. The check looks only at commits that are new, and not at the Mac programs' C part.

**Every pull request has two checks,** `pin` and `scripts`, and `master` can require both. `scripts` tests our scripts. `pin` sees that `cove/pin` has the right form and that upstream really has what it names; and if the commit or the version there is new, that the newest run of *Follow upstream* is finished, all green, and tested exactly that. To merge one:

1. **Look at the newest run of *Follow upstream*.** The check `pin` saw the one that was newest when the check ran. A later one that is not green changes neither the branch nor the check: find out why first. The branch's newest commit names the run that made it, in its last line, `Run: …`; an older one than the newest is fine if both tested the same commit.
2. **A security reviewer reads what changed upstream** between the two commits in `cove/pin`: with `git diff` in a clone, because GitHub's comparison page leaves things out when a change is large. That includes each Go module whose version changed in `go.mod`, compared with its version before, and files that are not text. The reviewer names the upstream commit they read and the pull request's head that goes with it.
3. **Somebody else merges exactly that head:** `gh pr merge <number> --merge --match-head-commit <head>`. If the daily run has moved the pull request on since, this refuses, and what is new is read first.

GitHub itself asks for a code owner's approval, takes it back when the pull request moves on, and asks for the two checks where they are required. It does not know whether anybody read the change.

When it stops:

- the summary says *did not run to its end*: a job was cancelled, often because GitHub had no free Mac. Nothing was found to be wrong: start the run again.
- *history was rewritten*, or *moved its tag*: find out why at upstream before anything else. Then change `cove/pin` by hand, in a pull request. Its check `pin` stays red, because the daily run is red until this is merged: run the tests and builds of that commit elsewhere, and somebody who may go around the required checks merges it.
- *does not fit* or *a file of its own*: upstream changed where our line or a file of ours goes. Change `cove/source.sh` or `cove/overlay/`.
- *a file that ours takes the place of*: read what upstream changed in it, change ours in `cove/overlay/` if needed, then put the new checksum into `cove/replaced`.
- *the same or a newer version than raised*: upstream has caught up. Empty `cove/raised`, but leave the file there: then nothing is raised.
- *is raised still needed* or *another module*: upstream's `go.mod` has changed around that library. Look whether its version there has the repair. If not, find one for `cove/raised` that fits.
- a module's licence is not known: read it, then add it to `cove/notices.py` if it may be shipped.

## A release

- **A version of upstream's:** merge the pull request *Upstream's version …*, from `follow-upstream-version`. That publishes it.
- **Something newer than upstream's last version:** run the workflow *Release* by hand with a commit of `master`. It publishes the `COMMIT` in that commit's `cove/pin`, with the first digits of it in the name.
- **The same code built differently** (another Go, another flag): raise `BUILD` in `cove/pin`.
- **While a release waits for its approval, merge nothing that changes a workflow.** GitHub then refuses to publish it. The run says so before it signs anything; start *Release* again.

Everything is tested again and built twice on separate machines; different bytes stop the release. The tag comes last, so a release that stops leaves none. A published version is never replaced. Our tags are named `cove-v…`, never like upstream's. The Mac programs need macOS 13, as their Go does. They are not signed by anybody: that happens later, elsewhere, and changes their checksum.

To check a file: `sha256sum -c SHA256SUMS --ignore-missing`, and `gh attestation verify <file> --repo runcove/mutagen --signer-workflow runcove/mutagen/.github/workflows/cove-release.yml`. The last part says which workflow has to have made it; without it, any workflow here would do.

## To stop it

Actions → *Follow upstream* → *Disable workflow*, and the same for *Release*. Or switch Actions off for the repository (Settings → Actions). Programs that are published stay. One bad version: mark its release as such in its text; do not reuse its name.

## If upstream is taken over

Somebody who can push to Mutagen could put bad code there. What they get here:

- It is **run** on a throw-away machine of GitHub's, in jobs with no secret and a token that can only read this public repository: the tests, and the start of the finished programs. Nothing those jobs make is used.
- It is **compiled** in other jobs, which never start it.
- It is **proposed**, if the tests are green. Green does not mean harmless: a person has to read the change. That is the one place where bad code can be stopped by looking.
- It is **published** only after somebody merged it.
- It reaches **Cove's users** only when, besides, a person puts the checksum of the new file into Cove. Cove runs no other file.

Bad code in a Go module is the same case; a module that differs from what the rest of the world got under its version is refused.
