<#
    deploy.ps1 - Copy GlassMail (and optionally MailProbe) into the Forever AddOns folder.

    The repo keeps "## Version: @project-version@" for the packager; the deployed
    copy gets "dev". The repo copy is never modified.

    The libraries are the embedded LibGlass-1.0 (the glass material) and
    LibMailbox-1.0 (the mailbox reader). The packager fetches them into Libs\
    (.pkgmeta externals); for a dev copy this script hands that job to each
    library's own deploy.ps1, which checks the copy, copies only the shipped
    files and prints its commit.
    By default each library is at its .pkgmeta pin: a clean cached copy from
    References\Tools\Use-LibAt.ps1 (-Pin -KeepSet -PassThru, #81), never the
    sibling checkout on whatever branch another session left it. An
    $env:LIBGLASS / $env:LIBMAILBOX set on purpose (Use-LibAt.ps1 -Lib LibGlass
    -PR <n> -Deploy) wins. If the pins can't be resolved, the deploy stops; it
    never falls back to the siblings. -SiblingLibs is the old way, for local
    library work: $env:LIBGLASS, else ..\LibGlass (LibMailbox the same way).

    Usage:
        pwsh Tools/deploy.ps1               # GlassMail
        pwsh Tools/deploy.ps1 -Probe        # ...and MailProbe
        pwsh Tools/deploy.ps1 -ProbeOnly    # just MailProbe
        pwsh Tools/deploy.ps1 -SiblingLibs  # with the sibling library checkouts

    MailProbe is a ForeverProbe module: -Probe and -ProbeOnly go through
    ForeverProbe's own deploy.ps1 -Module (#80; $env:FOREVERPROBE, else
    ..\ForeverProbe), which checks the module before copying anything, deploys
    the host, then the module, stamps its TOC (## X-FP-Commit) and lints its
    globals.
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\...\_forever_\Interface\AddOns"
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    [switch]$Probe,
    [switch]$ProbeOnly,
    [switch]$SiblingLibs
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $AddOnsPath)) { Write-Error "AddOns path not found: $AddOnsPath"; exit 1 }

. (Join-Path $PSScriptRoot "LibGlassPin.ps1")
$ForeverProbe = if ($env:FOREVERPROBE) { $env:FOREVERPROBE } else { Join-Path (Split-Path -Parent $RepoRoot) "ForeverProbe" }

# The libraries at their .pkgmeta pins, unless -SiblingLibs (#81). $libs is
# never copied into $env:, so a second deploy in this shell gets its own pins.
function Resolve-Libs {
    if ($SiblingLibs) {
        $script:LibGlass = if ($env:LIBGLASS) { $env:LIBGLASS } else { Join-Path (Split-Path -Parent $RepoRoot) "LibGlass" }
        $script:LibMailbox = if ($env:LIBMAILBOX) { $env:LIBMAILBOX } else { Join-Path (Split-Path -Parent $RepoRoot) "LibMailbox" }
        Write-Host "LibGlass from $script:LibGlass, LibMailbox from $script:LibMailbox (-SiblingLibs)"
        return
    }
    $useLibAt = "C:\Projects\WoW\References\Tools\Use-LibAt.ps1"
    if (-not (Test-Path -LiteralPath $useLibAt)) {
        Write-Error "Use-LibAt.ps1 not found at $useLibAt; nothing was deployed (-SiblingLibs deploys the sibling checkouts)"; exit 1
    }
    Write-Host "Libraries at their .pkgmeta pins (-SiblingLibs for the sibling checkouts):" -ForegroundColor DarkGray
    $libs = $null
    $global:LASTEXITCODE = 0
    try {
        $libs = & $useLibAt -Repo $RepoRoot -Pin -KeepSet -PassThru
    } catch {
        Write-Error "Use-LibAt.ps1 could not resolve the .pkgmeta pins: $_; nothing was deployed (-SiblingLibs deploys the sibling checkouts)"; exit 1
    }
    if ($LASTEXITCODE -ne 0 -or -not $libs -or -not $libs.LIBGLASS -or -not $libs.LIBMAILBOX) {
        Write-Error ("Use-LibAt.ps1 gave no copy of LibGlass and LibMailbox at their pins (exit $LASTEXITCODE); " +
            "nothing was deployed (-SiblingLibs deploys the sibling checkouts)"); exit 1
    }
    $script:LibGlass = $libs.LIBGLASS
    $script:LibMailbox = $libs.LIBMAILBOX
}

function Deploy-Addon {
    $dest = Join-Path $AddOnsPath "GlassMail"
    if (-not (Test-Path -LiteralPath (Join-Path $LibGlass "Tools\deploy.ps1"))) {
        Write-Error "LibGlass checkout not found at $LibGlass (clone github.com/Spotnick2/LibGlass there, or set `$env:LIBGLASS)"
        exit 1
    }
    Write-LibGlassPinStatus $RepoRoot $LibGlass "this deploy tests a library the release won't ship"
    # The library first: its deploy checks the checkout and may refuse, and a
    # refusal must leave the deployed addon as it was.
    & pwsh -NoProfile -File (Join-Path $LibGlass "Tools\deploy.ps1") -Addon GlassMail -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { Write-Error "LibGlass deploy refused; GlassMail was not touched"; exit 1 }
    if (-not (Test-Path -LiteralPath (Join-Path $LibMailbox "Tools\deploy.ps1"))) {
        Write-Error "LibMailbox checkout not found at $LibMailbox (clone github.com/Spotnick2/LibMailbox there, or set `$env:LIBMAILBOX)"
        exit 1
    }
    Write-LibGlassPinStatus $RepoRoot $LibMailbox "this deploy tests a library the release won't ship" "Libs/LibMailbox-1.0"
    & pwsh -NoProfile -File (Join-Path $LibMailbox "Tools\deploy.ps1") -Addon GlassMail -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { Write-Error "LibMailbox deploy refused; GlassMail was not touched"; exit 1 }
    Write-Host "Deploying GlassMail -> $dest" -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # The TOC is the list of what ships (subfolders included, e.g. Core\).
    $lua = @(Get-Content -LiteralPath (Join-Path $RepoRoot "GlassMail.toc") | ForEach-Object { $_.Trim() } |
        Where-Object { $_ -notmatch "^#" -and $_ -match "[.]lua$" })
    # Our own textures ship too (Media\*.tga).
    $media = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot "Media") -Filter *.tga -File -ErrorAction SilentlyContinue |
        ForEach-Object { "Media\" + $_.Name })
    $files = @("GlassMail.toc", "LICENSE") + $lua + $media
    foreach ($f in $files) {
        $src = Join-Path $RepoRoot $f
        $to = Join-Path $dest $f
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
        if ($f -like "*.toc") {
            (Get-Content -LiteralPath $src -Raw) -replace '## Version: @project-version@', '## Version: dev' |
                Set-Content -LiteralPath $to -NoNewline
        } else {
            Copy-Item -LiteralPath $src -Destination $to -Force
        }
        Write-Host "  $f"
    }
    # A Lua file removed from the repo must not linger where the client finds it.
    $keep = $files | ForEach-Object { $_.Replace("/", "\") }
    Get-ChildItem -LiteralPath $dest -File -Recurse | Where-Object { $_.FullName -notlike (Join-Path $dest "Libs\*") } |
        ForEach-Object {
            $rel = $_.FullName.Substring($dest.Length + 1)
            if ($keep -notcontains $rel) {
                Write-Host "  removing stale $rel" -ForegroundColor DarkYellow
                Remove-Item -LiteralPath $_.FullName -Force
            }
        }
}

# The probe and its host, through ForeverProbe's own deploy -Module (#80): it
# checks the module (TOC dependency, listed files, luac -p) before copying
# anything, the host included, then deploys the host, then the module (only
# the files its TOC lists), stamps its TOC and lints its globals.
function Deploy-Probe {
    if (-not (Test-Path -LiteralPath (Join-Path $ForeverProbe "Tools\deploy.ps1"))) {
        Write-Error "ForeverProbe checkout not found at $ForeverProbe (clone github.com/Spotnick2/ForeverProbe there, or set `$env:FOREVERPROBE)"
        exit 1
    }
    # An older ForeverProbe (before 63430bd, ForeverProbe#47) has no -Module:
    # PowerShell would take the unknown argument silently, deploy the host
    # alone and leave MailProbe missing or stale (Codex on #84).
    $fpDeploy = Join-Path $ForeverProbe "Tools\deploy.ps1"
    $fpParams = $null
    try { $fpParams = (Get-Command -Name $fpDeploy -ErrorAction Stop).Parameters } catch { }
    if (-not $fpParams -or -not $fpParams.ContainsKey("Module")) {
        Write-Error ("ForeverProbe at $ForeverProbe has no deploy.ps1 -Module: pull it (git -C `"$ForeverProbe`" " +
            "pull) or point `$env:FOREVERPROBE at a current checkout. Nothing was deployed for the probe.")
        exit 1
    }
    & pwsh -NoProfile -File $fpDeploy -AddOnsPath $AddOnsPath -Module (Join-Path $RepoRoot "Tools\MailProbe")
    # Its checks refuse before copying anything, but a copy that fails (an
    # unwritable folder) exits the same way after the host, or part of the
    # module, was written: this script can't tell which.
    if ($LASTEXITCODE -ne 0) {
        Write-Error ("ForeverProbe's deploy failed (exit $LASTEXITCODE). A refusal from its checks copied " +
            "nothing; a failure while copying may have left ForeverProbe or MailProbe partly deployed. " +
            "Its output above says which.")
        exit 1
    }
}

if (-not $ProbeOnly) { Resolve-Libs; Deploy-Addon }
if ($Probe -or $ProbeOnly) { Deploy-Probe }

Write-Host ""
Write-Host "/reload to load it." -ForegroundColor Yellow
Write-Host "In game:  /console scriptErrors 1   then   /gmail help   (probe: /fp mail, /fp steps; its lines in /fp)" -ForegroundColor Green
