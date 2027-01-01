<#
.SYNOPSIS
    Builds Snap.exe and publishes it as a GitHub release.

.EXAMPLE
    ./release.ps1              # patch bump: v0.1.0 -> v0.1.1
    ./release.ps1 minor        # v0.1.0 -> v0.2.0
    ./release.ps1 major        # v0.1.0 -> v1.0.0
    ./release.ps1 minor -DryRun  # build and preview notes, but don't tag, push or release
#>
param(
    [ValidateSet('patch', 'minor', 'major')]
    [string]$Bump = 'patch',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Stop-Release([string]$Message) {
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Invoke-Native {
    param([string]$File, [string[]]$Arguments)
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) {
        Stop-Release "'$File $($Arguments -join ' ')' failed with exit code $LASTEXITCODE."
    }
}

# 1. Safety checks
$branch = (git rev-parse --abbrev-ref HEAD).Trim()
if ($branch -ne 'master') {
    Stop-Release "Releases are made from master (you're on '$branch')."
}

$dirty = git status --porcelain --untracked-files=no
if ($dirty) {
    if ($DryRun) {
        Write-Host "WARNING: uncommitted changes - a real release would stop here." -ForegroundColor Yellow
    }
    else {
        Stop-Release "Commit or discard your changes first, so the exe matches the tag:`n$($dirty -join "`n")"
    }
}

Write-Host "Fetching origin..."
Invoke-Native git @('fetch', '--quiet', '--tags', 'origin', 'master')
$behind = [int](git rev-list --count HEAD..origin/master)
if ($behind -gt 0) {
    Stop-Release "master is $behind commit(s) behind origin/master. Pull first."
}

# 2. Version
$previousTag = git tag --list 'v*' --sort=-v:refname | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } | Select-Object -First 1
$parts = if ($previousTag) { $previousTag.TrimStart('v').Split('.') | ForEach-Object { [int]$_ } } else { @(0, 0, 0) }

switch ($Bump) {
    'major' { $parts = @(($parts[0] + 1), 0, 0) }
    'minor' { $parts = @($parts[0], ($parts[1] + 1), 0) }
    'patch' { $parts = @($parts[0], $parts[1], ($parts[2] + 1)) }
}

$version = $parts -join '.'
$tag = "v$version"

if (git tag --list $tag) {
    Stop-Release "Tag $tag already exists."
}

# 3. Release notes from conventional commits since the previous tag
$range = if ($previousTag) { "$previousTag..HEAD" } else { 'HEAD' }
$subjects = @(git log $range --format=%s --no-merges)
if ($subjects.Count -eq 0) {
    Stop-Release "No commits since $previousTag - nothing to release."
}

$groups = [ordered]@{ Features = @(); Fixes = @(); Docs = @(); Other = @() }
foreach ($subject in $subjects) {
    if ($subject -match '^(?<type>\w+)(\([^)]*\))?!?:\s*(?<text>.+)$') {
        $text = $Matches['text']
        switch ($Matches['type']) {
            'feat' { $groups.Features += $text }
            'fix' { $groups.Fixes += $text }
            'docs' { $groups.Docs += $text }
            default { $groups.Other += $subject }
        }
    }
    else {
        $groups.Other += $subject
    }
}

$notes = foreach ($name in $groups.Keys) {
    if ($groups[$name].Count -gt 0) {
        "## $name"
        $groups[$name] | ForEach-Object { "- $_" }
        ''
    }
}
$notes = ($notes -join "`n").Trim()

# 4. Tests and build
Write-Host "Running tests..."
# Release config, so a Debug copy of Snap that's running doesn't lock the build output.
Invoke-Native dotnet @('test', 'Snap.sln', '-c', 'Release', '--nologo', '--verbosity', 'quiet')

$outDir = Join-Path ([IO.Path]::GetTempPath()) "snap-release-$tag"
if (Test-Path $outDir) {
    Remove-Item -Recurse -Force $outDir
}

Write-Host "Publishing Snap.exe $version..."
Invoke-Native dotnet @('publish', 'src/Snap/Snap.csproj', '-c', 'Release', '-o', $outDir, "-p:Version=$version", '--nologo', '--verbosity', 'quiet')

$exe = Join-Path $outDir 'Snap.exe'
if (-not (Test-Path $exe)) {
    Stop-Release "Publish finished but $exe was not found."
}

$notesFile = Join-Path $outDir 'release-notes.md'
[IO.File]::WriteAllText($notesFile, $notes, (New-Object System.Text.UTF8Encoding $false))

# 5. Confirm
$sizeMb = [math]::Round((Get-Item $exe).Length / 1MB, 1)
Write-Host ""
Write-Host "Release $tag  (previous: $(if ($previousTag) { $previousTag } else { 'none' }))" -ForegroundColor Cyan
Write-Host "Asset:  $exe ($sizeMb MB)"
Write-Host ""
Write-Host $notes
Write-Host ""

if ($DryRun) {
    Write-Host "Dry run - nothing was tagged, pushed or released." -ForegroundColor Yellow
    exit 0
}

$answer = Read-Host "Release $tag? [y/N]"
if ($answer -notmatch '^(y|yes)$') {
    Write-Host "Cancelled."
    exit 0
}

# 6. Tag, push, release
Invoke-Native git @('tag', '-a', $tag, '-m', $tag)
Invoke-Native git @('push', '--atomic', 'origin', 'master', $tag)

gh release create $tag $exe --title $tag --notes-file $notesFile
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "The tag was pushed but creating the release failed. Retry with:" -ForegroundColor Red
    Write-Host "  gh release create $tag `"$exe`" --title $tag --notes-file `"$notesFile`""
    exit 1
}

Write-Host ""
Write-Host "Released $tag" -ForegroundColor Green
