<#
.SYNOPSIS
    Publishes each project sub-folder as a separate GitHub repository under nidamirza9.

.DESCRIPTION
    For every folder listed in $Projects this script will:
      1. Create a public GitHub repo via the REST API (skips if it already exists).
      2. Initialise a local git repo inside the folder (skips if already initialised).
      3. Stage all files, create an initial commit, and push to the new remote.

.PARAMETER Token
    GitHub Personal Access Token with the 'repo' scope.
    Generate one at: https://github.com/settings/tokens/new
    Required scopes: repo (full control of private repositories)

.EXAMPLE
    .\push-to-github.ps1 -Token "ghp_xxxxxxxxxxxxxxxxxxxx"

.NOTES
    Author  : Senior Automation Engineer
    Version : 1.0.0
    Target  : github.com/nidamirza9
#>

[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $Token
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Configuration ──────────────────────────────────────────────────────────────
$GitHubUser   = "nidamirza9"
$ApiBase      = "https://api.github.com"
$WorkspaceDir = $PSScriptRoot   # folder containing this script

# Map: local folder name → GitHub repo name + description
$Projects = [ordered]@{
    "404-finder-extension"    = @{ repo = "404-finder-extension";    desc = "Chrome extension to detect 404 broken links on any webpage" }
    "content-studio-harvester"= @{ repo = "content-studio-harvester"; desc = "Next.js content harvesting and studio tool" }
    "seo-meta-desktop"        = @{ repo = "seo-meta-desktop";        desc = "Python desktop app for SEO meta tag analysis" }
    "seo-meta-extension"      = @{ repo = "seo-meta-extension";      desc = "Chrome extension for SEO meta tag extraction" }
    "seo-meta-java"           = @{ repo = "seo-meta-java";           desc = "Java-based SEO meta analysis tool" }
    "tools"                   = @{ repo = "automation-tools";        desc = "Shared automation utility scripts" }
    "ui-compare"              = @{ repo = "ui-compare";              desc = "Visual UI comparison and reporting scripts" }
    "ui-compare-extension"    = @{ repo = "ui-compare-extension";    desc = "Chrome extension for side-by-side UI comparison" }
}

# ── Helpers ────────────────────────────────────────────────────────────────────
function Write-Step {
    param([string]$Message)
    Write-Host "`n$Message" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Message)
    Write-Host "  ✓ $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "  ⚠ $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "  ✗ $Message" -ForegroundColor Red
}

$Headers = @{
    Authorization = "Bearer $Token"
    Accept        = "application/vnd.github+json"
    "X-GitHub-Api-Version" = "2022-11-28"
}

function New-GitHubRepo {
    param(
        [string] $RepoName,
        [string] $Description
    )

    $CheckUrl = "$ApiBase/repos/$GitHubUser/$RepoName"
    try {
        Invoke-RestMethod -Uri $CheckUrl -Headers $Headers -Method Get | Out-Null
        Write-Warn "Repo '$RepoName' already exists on GitHub — skipping creation."
        return "https://github.com/$GitHubUser/$RepoName.git"
    }
    catch {
        if ($_.Exception.Response.StatusCode -ne 404) { throw }
    }

    $Body = @{
        name        = $RepoName
        description = $Description
        private     = $false
        auto_init   = $false
    } | ConvertTo-Json -Depth 3

    $Result = Invoke-RestMethod -Uri "$ApiBase/user/repos" -Headers $Headers -Method Post -Body $Body -ContentType "application/json"
    Write-Success "Created GitHub repo: https://github.com/$GitHubUser/$RepoName"
    return $Result.clone_url
}

function Publish-Project {
    param(
        [string] $FolderName,
        [string] $RepoName,
        [string] $Description
    )

    $LocalPath = Join-Path $WorkspaceDir $FolderName

    if (-not (Test-Path $LocalPath)) {
        Write-Warn "Folder '$FolderName' not found — skipping."
        return
    }

    Write-Step "[$FolderName] → github.com/$GitHubUser/$RepoName"

    # 1. Create remote repo
    $CloneUrl = New-GitHubRepo -RepoName $RepoName -Description $Description

    # 2. Init local git repo if needed
    $GitDir = Join-Path $LocalPath ".git"
    if (-not (Test-Path $GitDir)) {
        git -C $LocalPath init -b main | Out-Null
        Write-Success "Initialised local git repo."
    }
    else {
        Write-Warn "Git repo already initialised — reusing."
    }

    # 3. Set git identity (uses global config if already set)
    $IdentityName  = git config --global user.name  2>$null
    $IdentityEmail = git config --global user.email 2>$null

    if (-not $IdentityName) {
        git -C $LocalPath config user.name  $GitHubUser
        git -C $LocalPath config user.email "$GitHubUser@users.noreply.github.com"
    }

    # 4. Stage all files
    git -C $LocalPath add -A | Out-Null

    # 5. Check if there is anything to commit
    $Status = git -C $LocalPath status --porcelain
    if ($Status) {
        git -C $LocalPath commit -m "feat: initial commit" | Out-Null
        Write-Success "Created initial commit."
    }
    else {
        Write-Warn "Nothing new to commit."
    }

    # 6. Set remote (replace if it already exists)
    $ExistingRemote = git -C $LocalPath remote 2>$null
    if ($ExistingRemote -contains "origin") {
        git -C $LocalPath remote set-url origin $CloneUrl | Out-Null
    }
    else {
        git -C $LocalPath remote add origin $CloneUrl | Out-Null
    }

    # 7. Push
    git -C $LocalPath push -u origin main 2>&1 | ForEach-Object { Write-Host "    $_" }
    Write-Success "Pushed to https://github.com/$GitHubUser/$RepoName"
}

# ── Main ───────────────────────────────────────────────────────────────────────
Write-Host "`n========================================" -ForegroundColor Magenta
Write-Host " GitHub Publisher — nidamirza9"          -ForegroundColor Magenta
Write-Host "========================================`n" -ForegroundColor Magenta

# Validate token before doing any work
try {
    $User = Invoke-RestMethod -Uri "$ApiBase/user" -Headers $Headers -Method Get
    Write-Success "Authenticated as: $($User.login)"
}
catch {
    Write-Fail "Token validation failed. Check your PAT and try again."
    Write-Fail $_.Exception.Message
    exit 1
}

$SuccessCount = 0
$FailCount    = 0

foreach ($Entry in $Projects.GetEnumerator()) {
    try {
        Publish-Project `
            -FolderName  $Entry.Key `
            -RepoName    $Entry.Value.repo `
            -Description $Entry.Value.desc
        $SuccessCount++
    }
    catch {
        Write-Fail "Failed to publish '$($Entry.Key)': $($_.Exception.Message)"
        $FailCount++
    }
}

Write-Host "`n========================================" -ForegroundColor Magenta
Write-Host " Done.  Success: $SuccessCount   Failed: $FailCount" -ForegroundColor Magenta
Write-Host "========================================`n" -ForegroundColor Magenta
Write-Host "View your repos at: https://github.com/$GitHubUser?tab=repositories" -ForegroundColor Cyan
