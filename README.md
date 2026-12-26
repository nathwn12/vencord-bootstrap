# vencord-bootstrap

[![CI](https://github.com/nathwn12/vencord-bootstrap/actions/workflows/ci.yml/badge.svg)](https://github.com/nathwn12/vencord-bootstrap/actions/workflows/ci.yml)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)

Installs or repairs Vencord on every detected Discord install (Stable, PTB, Canary, Development) by driving upstream's released `VencordInstallerCli.exe`. This fork publishes only `vencord-setup.ps1` at the raw URL below; it makes no releases of its own.

## Install

```powershell
iex (irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1')
```

Preview first (changes nothing):

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1'))) -DryRun
```

## Configure it

| Switch | Effect |
| --- | --- |
| `-DryRun` | Print the plan; download, execute and modify nothing. |
| `-Repair` | Force a fresh copy of the Vencord builds via upstream `--repair`. |
| `-EngineSha256 <hash>` | Pin the engine by SHA256 (64 hex chars, optional `sha256:` prefix). Malformed exits 2; mismatch exits 1 without running the engine. |
| `-Json` | Emit one JSON result object; human text moves to the verbose stream. |
| `-IncludeOpenAsar` | Also install OpenAsar. `-ExcludeOpenAsar` restates the default and conflicts with it. |
| `-Branch <name>` | Target one branch: `stable`, `ptb`, `canary`, `development` (`dev` alias). |
| `-Location <path>` | Target one install directory. Conflicts with `-Branch`. |
| `-NoLaunch` | Do not start Discord after a successful run. |

Exit codes: `0` success, `1` install failure, `2` usage or detection error.

## Requirements

Windows 10 or 11 with the Discord app installed, Windows PowerShell 5.1 or newer (`pwsh` 7 works), and network access to `github.com`. No admin rights.

## Status

**Unverified** — as-is, use at your own risk.

## Links

- [Issues](https://github.com/nathwn12/vencord-bootstrap/issues)
- [Vencord Installer](https://github.com/Vencord/Installer)
- [GPL-3.0](LICENSE)
