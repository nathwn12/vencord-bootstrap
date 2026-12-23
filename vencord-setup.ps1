<#
.SYNOPSIS
    vencord-setup.ps1 - auto-detects Discord installs and installs/repairs Vencord on them.

.DESCRIPTION
    The one owned delta of the Installer2 fork. Detects existing Discord installs
    (stable / PTB / Canary / Development) under %LOCALAPPDATA%, then downloads the
    released VencordInstallerCli.exe once and drives it with its own flags
    (--install / --repair / --install-openasar / --location / --branch).
    Patching is NOT reimplemented here; the Go CLI is the engine, this script is the driver.

    Admin rights are NOT required (everything happens under %LOCALAPPDATA%).
    Requires Windows PowerShell 5.1 or newer (works on pwsh too).

    After an all-success run the script launches the Discord install(s) it just set up,
    using the install's own updater (Update.exe --processStart <Discord*.exe>, the
    canonical shortcut target) so it is agnostic to the branch (stable / PTB / canary /
    development); the executable name is resolved FROM THE INSTALL, never from a branch
    table. A launch failure prints a WARNING and never changes the exit code; -NoLaunch
    suppresses the launch entirely, and a dry run or a failed run never launches.

.USAGE - one-liner (runs with zero parameters: auto-detect, install/repair Vencord, no OpenAsar):
    iex (irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1')

.USAGE - parameterized form (dry-run / OpenAsar opt-in):
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/nathwn12/vencord-bootstrap/main/vencord-setup.ps1'))) -DryRun -IncludeOpenAsar

.PARAMETERS
    -DryRun           Print the plan (installs, patched state, exact CLI commands) and touch nothing.
    -Repair           Use upstream --repair for the main action on each install (force fresh Vencord builds; default OFF).
    -EngineSha256 <h> Optional SHA256 pin for VencordInstallerCli.exe (64 hex chars, optional 'sha256:' prefix); verified before execution.
    -Json             Emit one compressed JSON result object on the success stream; human text goes to the verbose stream.
    -Verbose          Print diagnostics (targets found, engine cache decision, pin result) on the verbose stream.
    -IncludeOpenAsar  Also install OpenAsar on each detected install (default OFF).
    -ExcludeOpenAsar  Explicit no-OpenAsar; identical to the default, exists for explicitness.
    -Branch <b>       Narrow targeting to one branch: stable | ptb | canary | development (alias: dev).
    -Location <path>  Narrow targeting to one Discord install base directory (e.g. %LOCALAPPDATA%\Discord).
    -NoLaunch         Do not launch the Discord install(s) after a successful run (default: launch them).

.NOTES
    Exit codes: 0 success (and dry-run, even when nothing is found) - 1 install failure - 2 usage/detection error.
    Every install is verified on disk after the engine runs (original asar renamed + stub in place); transient failures (Discord file lock) are retried up to twice, re-closing Discord first; deterministic failures end immediately.
    If Discord is running the script closes it automatically (graceful close first, then force-kill), so the patcher never hits errno 32.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Repair,
    [string]$EngineSha256 = '',
    [switch]$Json,
    [switch]$IncludeOpenAsar,
    [switch]$ExcludeOpenAsar,
    [string]$Branch = '',
    [string]$Location = '',
    [switch]$NoLaunch
)

function Invoke-VencordSetup {
    [CmdletBinding()]
    param(
        [switch]$DryRun,
        [switch]$Repair,
        [string]$EngineSha256 = '',
        [switch]$Json,
        [switch]$IncludeOpenAsar,
        [switch]$ExcludeOpenAsar,
        [string]$Branch = '',
        [string]$Location = '',
        [switch]$NoLaunch
    )

    $ErrorActionPreference = 'Stop'
    $jsonMode = [bool]$Json

    $cliUrl = 'https://github.com/Vencord/Installer/releases/latest/download/VencordInstallerCli.exe'
    $cliPath = Join-Path ([System.IO.Path]::GetTempPath()) 'VencordInstallerCli.exe'
    $pinNorm = ''
    $resultInstalls = New-Object System.Collections.Generic.List[object]

    $branchFolders = @{
        stable      = 'Discord'
        ptb         = 'DiscordPTB'
        canary      = 'DiscordCanary'
        development = 'DiscordDevelopment'
    }
    $validBranches = @('stable', 'ptb', 'canary', 'development', 'dev')

    function Out-Text([string]$Text) {
        if ($jsonMode) { Write-Verbose $Text } else { Write-Host $Text }
    }

    function Complete-Result([int]$Code, [string]$Message, [string[]]$Errs = @()) {
        if ($jsonMode) {
            $result = [pscustomobject][ordered]@{
                Ok             = [bool]($Code -eq 0)
                ExitCode       = $Code
                DryRun         = [bool]$DryRun
                Repair         = [bool]$Repair
                EngineSha256   = $pinNorm
                EnginePath     = $cliPath
                Message        = $Message
                Installs       = @($resultInstalls.ToArray())
                Errors         = @($Errs)
            }
            Write-Output (ConvertTo-Json -InputObject $result -Depth 4 -Compress)
        }
        if ($Code -ne 0) { exit $Code }
    }

    function Format-CliCommand([string]$ExePath, [string[]]$ExeArgs) {
        $parts = @('"' + $ExePath + '"')
        foreach ($a in $ExeArgs) {
            if ($a -match '\s') { $parts += '"' + $a + '"' } else { $parts += $a }
        }
        return ($parts -join ' ')
    }

    function Get-TargetSelectorArgs([string]$BranchNorm, [string]$Path) {
        if ($BranchNorm -and $BranchNorm -ne 'development') { return @('--branch', $BranchNorm) }
        return @('--location', $Path)
    }

    function Compare-AppDirName([string]$NameA, [string]$NameB) {
        $partsA = ($NameA -replace '^app-', '') -split '\.'
        $partsB = ($NameB -replace '^app-', '') -split '\.'
        $count = [Math]::Max($partsA.Count, $partsB.Count)
        for ($i = 0; $i -lt $count; $i++) {
            $numA = 0
            $numB = 0
            if ($i -lt $partsA.Count) { [void][int]::TryParse($partsA[$i], [ref]$numA) }
            if ($i -lt $partsB.Count) { [void][int]::TryParse($partsB[$i], [ref]$numB) }
            if ($numA -gt $numB) { return 1 }
            if ($numA -lt $numB) { return -1 }
        }
        return [string]::CompareOrdinal($NameA, $NameB)
    }

    function Get-DiscordInstall([string]$BasePath, [string]$BranchName) {
        if (-not (Test-Path -LiteralPath $BasePath -PathType Container)) { return $null }
        $bestDir = $null
        foreach ($d in (Get-ChildItem -LiteralPath $BasePath -Directory -Filter 'app-*')) {
            $resources = Join-Path $d.FullName 'resources'
            if (-not (Test-Path -LiteralPath (Join-Path $resources 'app.asar') -PathType Leaf)) { continue }
            if ($null -eq $bestDir -or (Compare-AppDirName $d.Name $bestDir.Name) -gt 0) {
                $bestDir = $d
            }
        }
        if ($null -eq $bestDir) { return $null }
        $patched = Test-Path -LiteralPath (Join-Path (Join-Path $bestDir.FullName 'resources') '_app.asar') -PathType Leaf
        return [pscustomobject]@{
            Branch  = $BranchName
            Path    = $BasePath
            AppDir  = $bestDir.FullName
            Patched = $patched
        }
    }

    function Invoke-Cli([string]$ExePath, [string[]]$ExeArgs) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $lines = New-Object System.Collections.Generic.List[string]
        & $ExePath @ExeArgs 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $line = $_.ToString() } else { $line = [string]$_ }
            Out-Text ('  ' + $line)
            [void]$lines.Add($line)
        }
        $code = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
        return [pscustomobject]@{ ExitCode = $code; Output = $lines }
    }

    function Test-EngineFile([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        if ((Get-Item -LiteralPath $Path).Length -le 0) { return $false }
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $b0 = $fs.ReadByte()
            $b1 = $fs.ReadByte()
        }
        finally {
            $fs.Close()
        }
        return ($b0 -eq 0x4D -and $b1 -eq 0x5A)
    }

    function Test-PatchApplied($t) {
        $res = Join-Path $t.AppDir 'resources'
        if (-not (Test-Path -LiteralPath (Join-Path $res '_app.asar') -PathType Leaf)) { return $false }
        $stub = Get-Item -LiteralPath (Join-Path $res 'app.asar') -ErrorAction SilentlyContinue
        if ($null -eq $stub) { return $false }
        return ($stub.Length -lt 64KB)
    }

    function Close-DiscordProcesses {
        $procs = @(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue)
        if ($procs.Count -eq 0) { return }
        foreach ($p in $procs) { [void]$p.CloseMainWindow() }
        $deadline = [DateTime]::UtcNow.AddSeconds(3)
        while ([DateTime]::UtcNow -lt $deadline) {
            if (@(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue).Count -eq 0) { break }
            Start-Sleep -Milliseconds 250
        }
        $left = @(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue)
        foreach ($p in $left) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        $deadline = [DateTime]::UtcNow.AddSeconds(2)
        while ([DateTime]::UtcNow -lt $deadline) {
            if (@(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue).Count -eq 0) { break }
            Start-Sleep -Milliseconds 250
        }
        if (@(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue).Count -gt 0) {
            Out-Text 'WARNING: could not close all Discord processes - the patcher may fail with errno 32.'
        }
        else {
            Out-Text 'Discord closed.'
        }
    }

    function Get-DiscordExeName($t) {
        $candidates = @(Get-ChildItem -LiteralPath $t.AppDir -Filter '*.exe' -File -ErrorAction SilentlyContinue)
        foreach ($c in $candidates) {
            if ($c.Name -eq 'updater_launcher.exe') { continue }
            if ($c.Name -like 'Discord*.exe') { return $c.Name }
        }
        if ($branchFolders.ContainsKey($t.Branch)) { return ($branchFolders[$t.Branch] + '.exe') }
        return $null
    }

    function Start-DiscordTarget($t) {
        $exeName = Get-DiscordExeName $t
        if (-not $exeName) {
            Out-Text ('WARNING: could not find a Discord executable in {0} - not launched.' -f $t.AppDir)
            return $false
        }
        try {
            $updater = Join-Path $t.Path 'Update.exe'
            if (Test-Path -LiteralPath $updater -PathType Leaf) {
                Start-Process -FilePath $updater -ArgumentList ('--processStart "{0}"' -f $exeName) -WorkingDirectory $t.Path
                Out-Text ('Launched {0}: "{1}" --processStart {2}' -f $t.Branch, $updater, $exeName)
            }
            else {
                $exePath = Join-Path $t.AppDir $exeName
                Start-Process -FilePath $exePath -WorkingDirectory $t.AppDir
                Out-Text ('Launched {0}: "{1}"' -f $t.Branch, $exePath)
            }
            return $true
        }
        catch {
            Out-Text ('WARNING: could not launch {0}: {1}' -f $t.Branch, $_.Exception.Message)
            return $false
        }
    }

    try {
        if ($env:OS -ne 'Windows_NT') {
            $msg = 'ERROR: This script supports Windows only.'
            Out-Text $msg
            Complete-Result 2 $msg @($msg)
        }
        if ($IncludeOpenAsar -and $ExcludeOpenAsar) {
            $msg = 'ERROR: -IncludeOpenAsar and -ExcludeOpenAsar are mutually exclusive.'
            Out-Text $msg
            Complete-Result 2 $msg @($msg)
        }
        if ($Branch -and $Location) {
            $msg = 'ERROR: -Branch and -Location are mutually exclusive.'
            Out-Text $msg
            Complete-Result 2 $msg @($msg)
        }
        $branchNorm = ''
        if ($Branch) {
            $branchNorm = $Branch.ToLowerInvariant()
            if ($validBranches -notcontains $branchNorm) {
                $msg = ("ERROR: -Branch must be one of: stable | ptb | canary | development (got '{0}')" -f $Branch)
                Out-Text $msg
                Complete-Result 2 $msg @($msg)
            }
            if ($branchNorm -eq 'dev') { $branchNorm = 'development' }
        }
        if ($EngineSha256) {
            $pinTry = $EngineSha256
            if ($pinTry.StartsWith('sha256:', [StringComparison]::OrdinalIgnoreCase)) { $pinTry = $pinTry.Substring(7) }
            $pinTry = $pinTry.ToLowerInvariant()
            if ($pinTry -notmatch '^[0-9a-f]{64}$') {
                $msg = "ERROR: -EngineSha256 must be 64 hexadecimal characters (optionally prefixed with 'sha256:')."
                Out-Text $msg
                Complete-Result 2 $msg @($msg)
            }
            $pinNorm = $pinTry
        }
        $wantOpenAsar = [bool]$IncludeOpenAsar

        Out-Text 'vencord-setup.ps1 - Vencord Installer driver'
        Out-Text ''
        if ($DryRun) {
            Out-Text 'Mode: DRY RUN (plan only - nothing will be downloaded, executed, or modified)'
            Out-Text ''
        }

        $baseDir = $env:LOCALAPPDATA
        if (-not $baseDir) {
            $msg = 'ERROR: %LOCALAPPDATA% is empty - cannot detect Discord installs.'
            Out-Text $msg
            Complete-Result 2 $msg @($msg)
        }

        $targets = @()
        if ($Location) {
            if (-not (Test-Path -LiteralPath $Location -PathType Container)) {
                $msg = ("ERROR: -Location '{0}' does not exist." -f $Location)
                Out-Text $msg
                Complete-Result 2 $msg @($msg)
            }
            $inst = Get-DiscordInstall -BasePath $Location -BranchName 'custom'
            if ($null -eq $inst) {
                $msg = ("ERROR: '{0}' is not a valid Discord install (no app-* dir containing resources\app.asar)." -f $Location)
                Out-Text $msg
                Complete-Result 2 $msg @($msg)
            }
            $targets += $inst
        }
        else {
            $scanList = @()
            if ($branchNorm) { $scanList = @($branchNorm) } else { $scanList = @('stable', 'ptb', 'canary', 'development') }
            foreach ($b in $scanList) {
                $dir = Join-Path $baseDir $branchFolders[$b]
                if (Test-Path -LiteralPath $dir -PathType Container) {
                    $inst = Get-DiscordInstall -BasePath $dir -BranchName $b
                    if ($null -ne $inst) { $targets += $inst }
                }
            }
        }

        Write-Verbose ("Targets found: {0}" -f $targets.Count)

        if ($targets.Count -eq 0) {
            Out-Text ("No Discord installs found under {0}." -f $baseDir)
            if ($DryRun) {
                Out-Text 'Nothing to do.'
                Complete-Result 0 'Nothing to do.'
                return   # dry-run with nothing found: exit 0
            }
            $msg = 'ERROR: none found. Install Discord first, then re-run this script.'
            Out-Text $msg
            Complete-Result 2 $msg @($msg)
        }

        Out-Text ("Detected {0} Discord install(s):" -f $targets.Count)
        $i = 0
        foreach ($t in $targets) {
            $i++
            $patchedTxt = 'N'
            if ($t.Patched) { $patchedTxt = 'Y' }
            Out-Text ("  [{0}] branch={1} patched={2} path={3}" -f $i, $t.Branch, $patchedTxt, $t.Path)
        }
        Out-Text ''

        $procs = @(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $names = (@($procs | Select-Object -ExpandProperty ProcessName -Unique) -join ', ')
            if ($DryRun) {
                Out-Text ("Discord running check: RUNNING ({0}) - the script will close it automatically before patching (graceful close, then force-kill)" -f $names)
            }
            else {
                Out-Text ("Closing Discord ({0}) to avoid file locks (errno 32)..." -f $names)
                Close-DiscordProcesses
            }
        }
        else {
            Out-Text 'Discord running check: not running'
        }
        Out-Text ''

        # Engine quirk (cli.go isValidBranch): --branch accepts only stable|ptb|canary|auto.
        # 'development' is therefore targeted via --location instead of --branch.
        $mainVerb = '--install'
        if ($Repair) { $mainVerb = '--repair' }
        $cliActions = @{}
        foreach ($t in $targets) {
            $action = @($mainVerb)
            $action += Get-TargetSelectorArgs -BranchNorm $branchNorm -Path $t.Path
            $cliActions[$t.Path] = $action
            [void]$resultInstalls.Add([pscustomobject]@{
                Branch   = $t.Branch
                Path     = $t.Path
                Patched  = [bool]$t.Patched
                Action   = (Format-CliCommand $cliPath $action)
                Verified = $false
                Launched = $false
            })
        }

        if ($DryRun) {
            Out-Text 'Plan:'
            if ($pinNorm) {
                Out-Text '  Engine SHA256 pin (-EngineSha256) will be verified before execution.'
            }
            $i = 0
            foreach ($t in $targets) {
                $i++
                Out-Text ("  would run: {0}" -f (Format-CliCommand $cliPath $cliActions[$t.Path]))
                if ($wantOpenAsar) {
                    $oaArgs = @('--install-openasar')
                    $oaArgs += Get-TargetSelectorArgs -BranchNorm $branchNorm -Path $t.Path
                    Out-Text ("  would run: {0}" -f (Format-CliCommand $cliPath $oaArgs))
                }
                if ($NoLaunch) {
                    Out-Text '  Launch skipped (-NoLaunch)'
                }
                else {
                    $exeName = Get-DiscordExeName $t
                    if ($exeName) {
                        $updater = Join-Path $t.Path 'Update.exe'
                        if (Test-Path -LiteralPath $updater -PathType Leaf) {
                            Out-Text ('  would launch: "{0}" --processStart {1}  (from {2})' -f $updater, $exeName, $t.Path)
                        }
                        else {
                            Out-Text ('  would launch: "{0}"  (from {1})' -f (Join-Path $t.AppDir $exeName), $t.Path)
                        }
                    }
                    else {
                        Out-Text ('  WARNING: could not find a Discord executable in {0} - would not launch.' -f $t.AppDir)
                    }
                }
            }
            Out-Text ''
            Out-Text 'Dry run complete - nothing was downloaded, executed, or modified.'
            Complete-Result 0 'Dry run complete - nothing was downloaded, executed, or modified.'
            return   # exit 0
        }

        $tls = [System.Net.ServicePointManager]::SecurityProtocol
        [System.Net.ServicePointManager]::SecurityProtocol = ($tls -bor [System.Net.SecurityProtocolType]::Tls12)
        $headResp = Invoke-WebRequest -Uri $cliUrl -Method Head -UseBasicParsing
        $headEtag = $null
        try { $headEtag = $headResp.Headers['ETag'] } catch { $headEtag = $null }
        if ($headEtag) { $headEtag = [string]$headEtag } else { $headEtag = $null }
        $headLength = 0
        try { $headLength = [long][string]$headResp.Headers['Content-Length'] } catch { $headLength = 0 }
        if (($headLength -le 0) -and ($headResp.RawContentLength -gt 0)) { $headLength = [long]$headResp.RawContentLength }
        $cliEtagPath = $cliPath + '.etag.txt'
        $useCache = $false
        if ($headEtag -and (Test-Path -LiteralPath $cliPath -PathType Leaf) -and (Test-Path -LiteralPath $cliEtagPath -PathType Leaf)) {
            $storedEtag = (Get-Content -LiteralPath $cliEtagPath -Raw)
            if ($null -ne $storedEtag) { $storedEtag = $storedEtag.Trim() }
            if ($storedEtag -and ($storedEtag -eq $headEtag) -and (Test-EngineFile $cliPath) -and (($headLength -le 0) -or ((Get-Item -LiteralPath $cliPath).Length -eq $headLength))) { $useCache = $true }
        }
        if ($useCache) {
            Write-Verbose 'Engine cache decision: cache hit (ETag, length and MZ match).'
            Unblock-File -LiteralPath $cliPath -ErrorAction SilentlyContinue
            Out-Text 'Using cached VencordInstallerCli.exe (already latest).'
            Out-Text ''
        }
        else {
            Write-Verbose 'Engine cache decision: cache miss - downloading.'
            Out-Text ("Downloading VencordInstallerCli.exe to {0} ..." -f $cliPath)
            $tempDir = [System.IO.Path]::GetDirectoryName($cliPath)
            $stagingPath = Join-Path $tempDir ([System.IO.Path]::GetRandomFileName())
            try {
                Invoke-WebRequest -Uri $cliUrl -OutFile $stagingPath -UseBasicParsing
                if (-not (Test-Path -LiteralPath $stagingPath -PathType Leaf)) {
                    throw 'Download failed: the installer executable was not written to the temp folder.'
                }
                if ((Get-Item -LiteralPath $stagingPath).Length -le 0) {
                    throw 'Download failed: the installer executable is empty.'
                }
                $fs = [System.IO.File]::OpenRead($stagingPath)
                $b0 = $fs.ReadByte()
                $b1 = $fs.ReadByte()
                $fs.Close()
                if ($b0 -ne 0x4D -or $b1 -ne 0x5A) {
                    throw 'Download failed: the downloaded file is not a valid Windows executable.'
                }
                if (Test-Path -LiteralPath $cliPath -PathType Leaf) {
                    $backupPath = Join-Path $tempDir ([System.IO.Path]::GetRandomFileName())
                    try {
                        [System.IO.File]::Replace($stagingPath, $cliPath, $backupPath)
                    }
                    finally {
                        if (Test-Path -LiteralPath $backupPath -PathType Leaf) { Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue }
                    }
                }
                else {
                    [System.IO.File]::Move($stagingPath, $cliPath)
                }
                if ($headEtag) {
                    Set-Content -LiteralPath $cliEtagPath -Value $headEtag -Encoding ASCII
                }
                elseif (Test-Path -LiteralPath $cliEtagPath -PathType Leaf) {
                    Remove-Item -LiteralPath $cliEtagPath -Force -ErrorAction SilentlyContinue
                }
                Unblock-File -LiteralPath $cliPath -ErrorAction SilentlyContinue
                Out-Text 'Download complete.'
                Out-Text ''
            }
            finally {
                if (Test-Path -LiteralPath $stagingPath -PathType Leaf) { Remove-Item -LiteralPath $stagingPath -Force -ErrorAction SilentlyContinue }
            }
        }

        if ($pinNorm) {
            $pinError = $null
            $pinActual = ''
            try {
                $shaAlg = [System.Security.Cryptography.SHA256]::Create()
                $pinStream = [System.IO.File]::OpenRead($cliPath)
                try { $pinHash = $shaAlg.ComputeHash($pinStream) }
                finally { $pinStream.Close(); $shaAlg.Dispose() }
                $pinActual = ([System.BitConverter]::ToString($pinHash) -replace '-', '').ToLowerInvariant()
            }
            catch {
                $pinError = ("ERROR: could not hash VencordInstallerCli.exe for -EngineSha256 verification: {0}" -f $_.Exception.Message)
            }
            if ($pinError) {
                Out-Text $pinError
                Complete-Result 1 $pinError @($pinError)
            }
            if ($pinActual -ne $pinNorm) {
                $msg = ("ERROR: VencordInstallerCli.exe SHA256 mismatch (expected {0}, actual {1}) - refusing to execute." -f $pinNorm, $pinActual)
                Out-Text $msg
                Complete-Result 1 $msg @($msg)
            }
            Write-Verbose 'Engine SHA256 pin check: match.'
        }

        $okCount = 0
        $failures = @()
        $i = 0
        foreach ($t in $targets) {
            $i++
            Out-Text ("[{0}/{1}] {2} ({3})" -f $i, $targets.Count, $t.Branch, $t.Path)

            $verb = 'install'
            if ($Repair) { $verb = 'repair' }
            $maxAttempts = 3   # initial run + up to 2 retries
            $done = $false
            for ($a = 1; $a -le $maxAttempts -and -not $done; $a++) {
                if ($a -gt 1) {
                    Out-Text ("  Retry {0}/{1} - closing Discord first..." -f ($a - 1), ($maxAttempts - 1))
                    Close-DiscordProcesses
                }
                Out-Text ("  Running: {0}" -f (Format-CliCommand $cliPath $cliActions[$t.Path]))
                $r = Invoke-Cli -ExePath $cliPath -ExeArgs $cliActions[$t.Path]
                if ($r.ExitCode -ne 0) {
                    $transient = (@($r.Output | Where-Object { $_ -match 'used by a different process|sharing violation' }).Count -gt 0)
                    if (-not $transient -or $a -ge $maxAttempts) {
                        Out-Text ("  FAILED: VencordInstallerCli.exe {0} exited with code {1}." -f $verb, $r.ExitCode)
                        $failures += ("{0} ({1})" -f $t.Branch, $t.Path)
                        break
                    }
                    continue
                }
                if (Test-PatchApplied $t) {
                    Out-Text '  Verified: patch is on disk.'
                    $resultInstalls[$i - 1].Verified = $true
                    $okCount++
                    $done = $true
                }
                elseif ($a -lt $maxAttempts) {
                    Out-Text ("  Verify failed - retrying (up to {0} retries)..." -f ($maxAttempts - 1))
                }
                else {
                    Out-Text '  FAILED: the engine reported success but the patch did not verify on disk.'
                    $failures += ("{0} ({1})" -f $t.Branch, $t.Path)
                }
            }

            if ($wantOpenAsar) {
                $oaArgs = @('--install-openasar')
                $oaArgs += Get-TargetSelectorArgs -BranchNorm $branchNorm -Path $t.Path
                Out-Text ("  Running: {0}" -f (Format-CliCommand $cliPath $oaArgs))
                $roa = Invoke-Cli -ExePath $cliPath -ExeArgs $oaArgs
                $alreadyInstalled = $false
                if ($roa.ExitCode -eq 1) {
                    foreach ($ln in $roa.Output) {
                        if ($ln -match 'OpenAsar already installed') { $alreadyInstalled = $true }
                    }
                }
                if ($roa.ExitCode -eq 0) {
                    Out-Text '  OpenAsar installed.'
                }
                elseif ($alreadyInstalled) {
                    Out-Text '  OpenAsar is already installed on this install - nothing to do.'
                }
                else {
                    Out-Text ("  FAILED: VencordInstallerCli.exe --install-openasar exited with code {0}." -f $roa.ExitCode)
                    $failures += ("{0} ({1}) [openasar]" -f $t.Branch, $t.Path)
                }
            }
            Out-Text ''
        }

        $doneMsg = ("Done: {0} install(s) processed successfully, {1} failed." -f $okCount, $failures.Count)
        Out-Text $doneMsg
        if ($failures.Count -gt 0) {
            foreach ($f in $failures) { Out-Text ("  failed: {0}" -f $f) }
            Out-Text 'Close Discord if it is running, then re-run this script to retry.'
            Complete-Result 1 $doneMsg @($failures)
        }
        Out-Text 'Vencord is set up.'
        if ($NoLaunch) {
            Out-Text 'Launch skipped (-NoLaunch). Restart Discord to load it.'
        }
        else {
            $launched = 0
            $li = 0
            foreach ($t in $targets) {
                $li++
                if ((Test-PatchApplied $t) -and (Start-DiscordTarget $t)) {
                    $resultInstalls[$li - 1].Launched = $true
                    $launched++
                }
            }
            if ($launched -gt 0) {
                Out-Text ("Launched {0} Discord install(s) - Discord is starting with Vencord loaded." -f $launched)
            }
            else {
                Out-Text 'Restart Discord to load it.'
            }
        }
        Complete-Result 0 'Vencord is set up.'
    }
    catch {
        $msg = ("ERROR: {0}" -f $_.Exception.Message)
        Out-Text $msg
        Complete-Result 1 $msg @($msg)
    }
}

if (-not $env:VENCORD_SETUP_IMPORTED) {
    Invoke-VencordSetup @PSBoundParameters
}
