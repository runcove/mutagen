# Mutagen, built without its SSPL part

This is a fork of [Mutagen](https://github.com/mutagen-io/mutagen). It publishes Mutagen's programs without the code under the Server Side Public License that the project's own programs contain, for [Cove](https://github.com/runcove/cove) and anybody else. The version name differs, and Zstandard and XXH128, which Mutagen has only in that part, come from free libraries. One library is newer than Mutagen's own, because of a known weak spot.

**Ours are only the folder [`cove/`](../cove), the workflows in `.github/workflows/`, `.github/CODEOWNERS` and this page.** Everything else is Mutagen's code as it was when this fork was made. It is not kept up to date and nothing is built from it: each build fetches the upstream commit that [`cove/pin`](../cove/pin) names.

How it works, how to cut a release and how to stop it: [`cove/README.md`](../cove/README.md). Mutagen's own introduction: [`README.md`](../README.md).

This is not a project of Mutagen's makers. Please don't report problems with these programs to them.
