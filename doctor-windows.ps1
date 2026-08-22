[CmdletBinding()]
param(
    [string]$TargetRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifestPath = Join-Path $repoRoot 'manifests\skills.lock.json'

function Get-InstallRoot {
    param([string]$RequestedRoot)

    if ($RequestedRoot) {
        return [System.IO.Path]::GetFullPath($RequestedRoot)
    }
    $userProfile = [Environment]::GetFolderPath('UserProfile')
    $agentsRoot = Join-Path $userProfile '.agents\skills'
    $legacyRoot = Join-Path $userProfile '.codex\skills'
    if (Test-Path -LiteralPath $agentsRoot -PathType Container) {
        return $agentsRoot
    }
    if (Test-Path -LiteralPath $legacyRoot -PathType Container) {
        return $legacyRoot
    }
    return $agentsRoot
}

function Get-FrontMatterName {
    param([Parameter(Mandatory = $true)][string]$Path)

    $text = [System.IO.File]::ReadAllText($Path)
    $frontMatter = [regex]::Match($text, '\A---\r?\n(?<body>.*?)\r?\n---(?:\r?\n|$)', 'Singleline')
    if (-not $frontMatter.Success) {
        return $null
    }
    $nameMatch = [regex]::Match($frontMatter.Groups['body'].Value, '(?m)^\s*name\s*:\s*(?<value>.+?)\s*$')
    if (-not $nameMatch.Success) {
        return $null
    }
    return $nameMatch.Groups['value'].Value.Trim().Trim('"', "'")
}

if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Write-Error "Manifest not found: $manifestPath"
    exit 1
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$skills = @($manifest.skills)
$uniqueNames = @($skills | ForEach-Object { ([string]$_.name).ToLowerInvariant() } | Sort-Object -Unique)
if ($skills.Count -ne 38 -or $uniqueNames.Count -ne 38) {
    Write-Error "Manifest must contain exactly 38 unique skill names."
    exit 1
}

$resolvedTargetRoot = Get-InstallRoot -RequestedRoot $TargetRoot
$failures = New-Object System.Collections.Generic.List[string]
$valid = 0

foreach ($skill in $skills) {
    $expectedName = [string]$skill.name
    $skillFile = Join-Path (Join-Path $resolvedTargetRoot $expectedName) 'SKILL.md'
    if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) {
        $failures.Add("MISSING $expectedName")
        continue
    }
    $actualName = Get-FrontMatterName -Path $skillFile
    if ($actualName -ne $expectedName) {
        $failures.Add("NAME $expectedName expected='$expectedName' actual='$actualName'")
        continue
    }
    $valid++
    Write-Host "[OK] $expectedName"
}

Write-Host "Target: $resolvedTargetRoot"
Write-Host "Valid: $valid/38"
if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Host "[FAIL] $failure" -ForegroundColor Red
    }
    exit 1
}

Write-Host 'Doctor passed: all 38 skills have matching SKILL.md front matter.'
