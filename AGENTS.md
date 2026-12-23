# vencord-bootstrap — script-only Vencord setup (personal use)

This repo is ONE product: `vencord-setup.ps1`. It auto-detects Discord
installs and drives upstream's official released engine
(`VencordInstallerCli.exe`, downloaded at run time) with its own flags.
Patching is NOT reimplemented here. All credit to Vencord upstream.

## File map

- `vencord-setup.ps1` — the product. The only executable thing here.
- `README.md` — user-facing install docs (owned by quill).
- `LICENSE` — upstream's license, kept with the fork.
- `.github/workflows/ci.yml` — dry-run smoke test on push and pull requests.
- `PSScriptAnalyzerSettings.psd1` — analyzer settings for the CI lint step.

## Editing the script

- Keep it pure ASCII, no BOM. A BOM breaks `irm`/`scriptblock` parsing.
- Verify every change: `powershell -NoProfile -ExecutionPolicy Bypass -File vencord-setup.ps1 -DryRun` — the exact command CI runs. It prints the plan or `Nothing to do.` and exits 0; a docs-only PR skips it.
- CI also runs PSScriptAnalyzer against `vencord-setup.ps1` using `PSScriptAnalyzerSettings.psd1` when code changes; that step is CI-only and never a runtime dependency.
- `raw.githubusercontent` caches ~5 min. Never judge a fresh push by an
  immediate fetch — retry before concluding anything is broken.

## Branches

- `main` = the product. This is the only live branch.
- `feat/vencord-main` = frozen history. Kept so old raw URLs keep
  resolving; never merge into it, never build on it.
- Fork-era session notes live in `.docs/` on frozen `feat/vencord-main`.

## Removed (do NOT re-add)

- The Go engine mirror + `sync-upstream` machinery + release/winget
  workflows. Nothing consumed them: the script downloads upstream's
  released engine at run time, the fork has zero releases, and the
  6-hourly sync served no consumer. That is why they are gone.
- No releases and no tags of our own. This is a track-only fork of `Vencord/Installer`: the deliverable is `vencord-setup.ps1` at the raw `main` URL, not a published release. The `v*` tags present in a clone are inherited from upstream and point to upstream commits; never treat them as fork versions or bump them here.
