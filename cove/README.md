# Mutagen, built without its SSPL part

[Mutagen](https://github.com/mutagen-io/mutagen) keeps a folder the same on two computers. Its code is MIT, but the programs its project publishes also contain code under the Server Side Public License (its folder `sspl/`). This repository follows Mutagen and publishes programs without that part, for [Cove](https://github.com/runcove/cove) and anybody else. It is not a project of Mutagen's makers.

## What differs from upstream

**One line: the version name**, for example `0.19.0-cove1`. (Under the name `dev` Mutagen keeps its files in other places; and the half in a VM is found by this name.) And the folder `sspl/` is deleted before the build. There is no code of ours in a program.

Our own files are under the MIT licence, as Mutagen is ([`LICENSE`](../LICENSE)).

Ours are this folder, `.github/workflows/`, `.github/CODEOWNERS` and `.github/README.md`; upstream's own workflow is removed. The rest of the branch `master` is Mutagen's code as it was when this fork was made. **It is not kept up to date and nothing is built from it:** `cove/pin` names upstream's commit, and each build fetches exactly that one. So upstream's changes never have to be merged here, and its workflows never come here.

| | |
|---|---|
| `cove/pin` | upstream's commit and version, the Go toolchain, our build number |
| `cove/source.sh`, `sums.sh` | fetch that commit, change the one line; compare its modules with Go's checksum database |
| `cove/test.sh`, `overlay/` | upstream's tests, and ours of what Cove relies on |
| `cove/build.sh`, `pack.py`, `notices.py` | the programs, the archives, the licence texts |
| `cove/check.sh` | looks at the finished files: nothing under the SSPL, every licence text there, Mac programs that can watch files |
| `cove/takeover.sh`, `release.sh` | follow upstream, publish |
| `cove/selftest.sh`, `selftest-real.sh` | tests of all these; the second one downloads and builds |

## Each day

The workflow *Follow upstream* looks for a new commit on upstream's default branch and for a new version. It runs the tests and builds and checks every file. If all is green, it opens or updates a pull request that changes `cove/pin` only. If not, the run is red, and a pull request that is still open says so in a comment. **It never changes `master`: a person reads what changed upstream and merges.**

The pull request has no checks of its own, because GitHub starts none for a pull request made by a workflow. The run it names is the proof. To merge one:

1. **Open that run** and see that all of it is green, for the commit in the pull request. If a comment names a later run that was red, find out why first.
2. **A security reviewer reads what changed upstream** between the two commits in `cove/pin`: with `git diff` in a clone, because GitHub's comparison page leaves things out when a change is large. That includes each Go module whose version changed in `go.mod`, compared with its version before, and files that are not text. The reviewer names the upstream commit they read and the pull request's head that goes with it.
3. **Somebody else merges exactly that head:** `gh pr merge <number> --merge --match-head-commit <head>`. If the daily run has moved the pull request on since, this refuses, and what is new is read first.

GitHub itself only asks for a code owner's approval, and takes it back when the pull request moves on. It does not check the rest.

When it stops:

- *history was rewritten*, or *moved its tag*: find out why at upstream before anything else. Then change `cove/pin` by hand, in a pull request.
- *does not fit* or *a file of its own*: upstream changed where our line or our test goes. Change `cove/source.sh` or `cove/overlay/`.
- a module's licence is not known: read it, then add it to `cove/notices.py` if it may be shipped.

## A release

- **A version of upstream's:** merge the pull request *Upstream's version …*. That publishes it.
- **Something newer than upstream's last version:** run the workflow *Release* by hand with a commit of `master`. It publishes the `COMMIT` in that commit's `cove/pin`, with the first digits of it in the name.
- **The same code built differently** (another Go, another flag): raise `BUILD` in `cove/pin`.

Everything is tested again and built twice on separate machines; different bytes stop the release. The tag comes last, so a release that stops leaves none. A published version is never replaced. Our tags are named `cove-v…`, never like upstream's. The Mac programs are not signed by anybody: that happens later, elsewhere, and changes their checksum.

To check a file: `sha256sum -c SHA256SUMS --ignore-missing`, and `gh attestation verify <file> --repo runcove/mutagen --signer-workflow runcove/mutagen/.github/workflows/cove-release.yml`. The last part says which workflow has to have made it; without it, any workflow here would do.

## To stop it

Actions → *Follow upstream* → *Disable workflow*, and the same for *Release*. Or switch Actions off for the repository (Settings → Actions). Programs that are published stay. One bad version: mark its release as such in its text; do not reuse its name.

## If upstream is taken over

Somebody who can push to Mutagen could put bad code there. What they get here:

- It is **run** on a throw-away machine of GitHub's, in a job with no secret and a token that can only read this public repository. Nothing that job makes is used.
- It is **compiled** in other jobs, which never start it.
- It is **proposed**, if the tests are green. Green does not mean harmless: a person has to read the change. That is the one place where bad code can be stopped by looking.
- It is **published** only after somebody merged it.
- It reaches **Cove's users** only when, besides, a person puts the checksum of the new file into Cove. Cove runs no other file.

Bad code in a Go module is the same case; a module that differs from what the rest of the world got under its version is refused.
