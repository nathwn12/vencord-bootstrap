<h1 align="center">vencord-bootstrap</h1>
<p align="center"><strong>Install and repair Vencord from the official upstream release with one PowerShell line.</strong></p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-Windows--64bit-2b3137?logo=Windows&logoColor=white" alt="Platform" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-green" alt="GPL-3.0" /></a>
</p>

## Why vencord-bootstrap

Installing Vencord normally means finding the right installer for each Discord branch and running it by hand. This script finds every standard install, drives the official released CLI and verifies the result, from one line you can paste into PowerShell.

This is a **track-only fork** of [Vencord/Installer](https://github.com/Vencord/Installer). We publish one script — `vencord-setup.ps1` at the raw URL below — and nothing else: no releases and no version tags of our own. The `v`-tagged releases in the upstream repository belong to Vencord and are the engine this script checks for and downloads at run time; they are not releases of this fork.

- **Every branch in one run.** Stable, PTB, Canary and Development are detected and patched together.
- **Upstream engine.** It checks Vencord's released `VencordInstallerCli.exe` against the latest release on every run and reuses the cached copy in the temp folder when it is already current; patching is not reimplemented here.
- **Verified afterwards.** Each install is checked on disk and launched through its own updater on success.
- **Dry run first.** `-DryRun` prints the exact plan and changes nothing.

## Install

```powershell
iex (irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1')
```

The one-liner finds every standard Discord install (stable, PTB, Canary, Development), checks the
cached `VencordInstallerCli.exe` in the temp folder against upstream's latest release and downloads
it only when needed, then installs or repairs Vencord on each install and launches it. Run it again
whenever you want a repair. Repeat runs use upstream's `--install` action even on an already-patched
install; upstream re-patches it and reuses the Vencord builds in `%APPDATA%\Vencord\dist` when they
are current and complete. If those builds ever look corrupted, run again with `-Repair` to force a fresh copy (unless your environment requests a dev build); deleting the dist folder by hand is only a fallback.
If temp cleanup removes the cached engine, the next run downloads it again. For OpenAsar, use the
parameterised form:

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1'))) -IncludeOpenAsar
```

## Use it

The one-liner downloads and runs a remote script directly. Download and read `vencord-setup.ps1` before running it, then start with `-DryRun`. The engine comes from Vencord's `latest` release and is checked against that release on every real run. By default it stays unpinned: the script checks only its ETag, length and MZ header, so authenticity rests with Vencord upstream. You can pin the engine yourself with `-EngineSha256` (see Configure it); upstream publishes no checksum file, so the pin value is yours to supply, and pinning the engine does not pin the Vencord builds it downloads, which still come from upstream's latest release. If that check or a needed download fails, the run stops with exit `1` instead of using an older cached copy. To avoid a changing script, pin the raw URL to a commit.

Start with a dry run. It prints the plan and the exact engine commands, and changes nothing:

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1'))) -DryRun
```

Then run the first command. During a real run the script:

- Closes Discord before patching, so a file lock cannot block the engine, and retries a transient failure twice.
- Verifies each install on disk after the engine exits: the original asar is renamed and the stub is in place.
- Launches every patched install through its own updater when the run succeeds.

Exit codes: `0` success, including a dry run that finds no install; `1` install failure, such as the download or the engine failing; `2` usage or detection error, such as conflicting switches, an unknown branch, or a malformed `-EngineSha256` value. An `-EngineSha256` mismatch also exits `1`, without running the engine.

## Configure it

Every switch is optional. The defaults install or repair all detected installs, keep OpenAsar off, and launch Discord afterwards.

| Switch | Default | Effect |
| --- | --- | --- |
| `-DryRun` | off | Print the plan; download, execute and modify nothing. |
| `-Repair` | off | Use upstream `--repair` as the main action on each install, forcing a fresh copy of the Vencord builds (unless a dev-build environment is inherited). OpenAsar handling is unchanged. |
| `-EngineSha256 <hash>` | unpinned | Pin `VencordInstallerCli.exe` by SHA256 before it runs. Accepts 64 hex characters with an optional `sha256:` prefix; either way the pin is normalized to lowercase hex. A malformed value exits `2`; a mismatch exits `1` and the engine is not executed. The Vencord builds the engine downloads are not covered by this pin. |
| `-Json` | off | Print one JSON result object instead of human text (see below). |
| `-Verbose` | off | Also print diagnostics (targets found, engine cache decision, pin result) on the verbose stream. |
| `-IncludeOpenAsar` | off | Also install OpenAsar on each detected install. |
| `-ExcludeOpenAsar` | off | Restate the default; cannot be combined with `-IncludeOpenAsar`. |
| `-Branch <name>` | all detected | One branch: `stable`, `ptb`, `canary`, `development` (alias `dev`). |
| `-Location <path>` | all detected | One install base directory; cannot be combined with `-Branch`. |
| `-NoLaunch` | launch | Do not start Discord after a successful run. |

With `-Json`, human text moves to the verbose stream and the success output is a single compressed JSON object with these fields: `Ok`, `ExitCode`, `DryRun`, `Repair`, `EngineSha256` (empty when unset), `EnginePath`, `Message`, `Installs` and `Errors`. Each entry in `Installs` has `Branch`, `Path`, `Patched`, `Action` (the full engine argument string for that install), `Verified` and `Launched`; `Errors` holds one string per failure. Exit codes are unchanged. Pass `-Json` together with `-Verbose` to read the human text on the verbose stream while stdout stays JSON-only. Save the output with an explicit encoding, for example `Out-File -Encoding utf8`, because the default file encoding differs between PowerShell editions.

One branch, with OpenAsar, without launching:

```powershell
$script = irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1'
& ([scriptblock]::Create($script)) -Branch canary -IncludeOpenAsar -NoLaunch
```

## Requirements

- Windows 10 or 11, with the Discord desktop app already installed on at least one branch.
- Windows PowerShell 5.1 or newer; `pwsh` 7 works too.
- Network access to `github.com` for the script and to check for or download the engine. No admin rights.

## Development

The repository is one script. Edit `vencord-setup.ps1`, keep it pure ASCII with no BOM, and prove it before committing:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File vencord-setup.ps1 -DryRun
```

That command exits `0` and prints either the plan or `Nothing to do.` when no Discord install exists. CI runs exactly that command on `windows-latest` for every push to `main` and every pull request, in `.github/workflows/ci.yml`. CI also runs a PSScriptAnalyzer step over `vencord-setup.ps1`. A pull request that only touches Markdown, `docs/` or `LICEN[CS]E` reports the check green without running it.

## Status

**Live script, no releases** — the raw URL on `main` is the delivery channel, so a change there reaches the one-liner immediately. Pin the URL to a commit if you need a fixed copy.

## Links

- [Issues](https://github.com/nathwn12/vencord-bootstrap/issues)
- [Vencord Installer](https://github.com/Vencord/Installer)
- [Vencord](https://github.com/Vendicated/Vencord)
- [VencordInstallerCli.exe](https://github.com/Vencord/Installer/releases)
- [GPL-3.0](LICENSE)

<p align="center"><sub>Built by nathwn12</sub></p>
