[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$manifestPath = Join-Path $repoRoot 'manifests\skills.lock.json'
$failures = New-Object System.Collections.Generic.List[string]

function Add-Failure {
    param([string]$Message)
    $script:failures.Add($Message)
}

function Get-SafeChildPath {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        throw "Path must be relative: $RelativePath"
    }
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $rootFull $RelativePath))
    $prefix = $rootFull + [System.IO.Path]::DirectorySeparatorChar
    if (-not $candidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Path escapes repository root: $RelativePath"
    }
    return $candidate
}

if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Add-Failure "Manifest not found: $manifestPath"
}
else {
    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        $skills = @($manifest.skills)
        if ($skills.Count -ne 38) {
            Add-Failure "Manifest contains $($skills.Count) skills instead of 38."
        }

        $names = @($skills | ForEach-Object { ([string]$_.name).ToLowerInvariant() })
        $uniqueNames = @($names | Sort-Object -Unique)
        if ($uniqueNames.Count -ne $names.Count) {
            Add-Failure 'Manifest contains duplicate skill names.'
        }

        foreach ($skill in $skills) {
            $name = [string]$skill.name
            if ($name -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
                Add-Failure "Invalid skill name: $name"
            }
            if (-not $manifest.upstreams.PSObject.Properties.Name.Contains([string]$skill.upstream)) {
                Add-Failure "Unknown upstream '$($skill.upstream)' for $name."
                continue
            }
            $upstream = $manifest.upstreams.([string]$skill.upstream)
            if ([string]$upstream.commit -notmatch '^[0-9a-fA-F]{40}$') {
                Add-Failure "Upstream '$($skill.upstream)' is not pinned to a full commit."
            }
            if (-not [string]$upstream.license_spdx -or -not [string]$upstream.license_status) {
                Add-Failure "License metadata is incomplete for '$($skill.upstream)'."
            }

            $mode = [string]$skill.install_mode
            if ($mode -in @('original-overlay', 'overlay')) {
                if (-not $skill.PSObject.Properties.Name.Contains('overlay_path')) {
                    Add-Failure "Overlay path missing for $name."
                    continue
                }
                try {
                    $overlay = Get-SafeChildPath -Root $repoRoot -RelativePath ([string]$skill.overlay_path)
                    if (-not (Test-Path -LiteralPath $overlay -PathType Container)) {
                        Add-Failure "Overlay directory missing for $name."
                    }
                    elseif (-not (Test-Path -LiteralPath (Join-Path $overlay 'SKILL.md') -PathType Leaf)) {
                        Add-Failure "Overlay SKILL.md missing for $name."
                    }
                }
                catch {
                    Add-Failure $_.Exception.Message
                }
            }
            elseif ($mode -notin @('upstream-fetch', 'copy-skill')) {
                Add-Failure "Unsupported install_mode '$mode' for $name."
            }

            if ($skill.PSObject.Properties.Name.Contains('reference_files')) {
                foreach ($reference in @($skill.reference_files)) {
                    if ($reference -is [string]) {
                        $referenceSource = [string]$reference
                        $referenceTarget = Join-Path 'references' (Split-Path -Leaf $referenceSource)
                    }
                    else {
                        $referenceSource = [string]$reference.source_path
                        $referenceTarget = [string]$reference.target_path
                    }
                    if (-not $referenceSource -or -not $referenceTarget) {
                        Add-Failure "Invalid reference_files entry for $name."
                        continue
                    }
                    try {
                        $pathCheckRoot = Join-Path $repoRoot '.reference-path-check'
                        [void](Get-SafeChildPath -Root $pathCheckRoot -RelativePath $referenceSource)
                        $destination = Get-SafeChildPath -Root $pathCheckRoot -RelativePath $referenceTarget
                        $referencesPrefix = [System.IO.Path]::GetFullPath((Join-Path $pathCheckRoot 'references')).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
                        if (-not $destination.StartsWith($referencesPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                            Add-Failure "Reference target must be inside references/ for ${name}: $referenceTarget"
                        }
                    }
                    catch {
                        Add-Failure $_.Exception.Message
                    }
                }
            }
        }
    }
    catch {
        Add-Failure "Manifest JSON validation failed: $($_.Exception.Message)"
    }
}

$hardcodedUserPath = '(?i)(?:[A-Z]:[\\/](?:Users|Documents and Settings)[\\/][^\\/\s''"]+|/(?:Users|home)/[^/\s''"]+)'
$sensitiveWord = '(?i)(?:api[_ -]?key|access[_ -]?token|auth[_ -]?token|client[_ -]?secret|password)'
$assignedCredential = $sensitiveWord + '\s*["'']?\s*[:=]\s*["''](?<value>[^"'']{12,})["'']'
$tokenPrefixes = @(
    ('gh' + 'p_[A-Za-z0-9]{30,}'),
    ('github_pat_' + '[A-Za-z0-9_]{40,}'),
    ('sk' + '-[A-Za-z0-9]{20,}'),
    ('AK' + 'IA[0-9A-Z]{16}'),
    ('AI' + 'za[0-9A-Za-z_-]{30,}'),
    ('xo' + '[abprs]-[A-Za-z0-9-]{20,}')
)
$privateKeyMarker = '-----BEGIN ' + '(?:RSA |EC |OPENSSH )?' + 'PRIVATE KEY-----'
$textExtensions = @('.json', '.md', '.ps1', '.sh', '.txt', '.toml', '.yaml', '.yml', '.gitignore')

foreach ($file in @(Get-ChildItem -LiteralPath $repoRoot -Recurse -Force -File)) {
    if ($file.FullName -match '[\\/]\.git[\\/]') {
        continue
    }
    if ($file.Name -ne '.gitignore' -and $textExtensions -notcontains $file.Extension.ToLowerInvariant()) {
        continue
    }

    $text = [System.IO.File]::ReadAllText($file.FullName)
    $relative = $file.FullName.Substring($repoRoot.Length).TrimStart('\', '/')
    if ([regex]::IsMatch($text, $hardcodedUserPath)) {
        Add-Failure "Hard-coded user path found in $relative."
    }
    if ([regex]::IsMatch($text, $privateKeyMarker)) {
        Add-Failure "Private-key material found in $relative."
    }
    foreach ($prefix in $tokenPrefixes) {
        if ([regex]::IsMatch($text, $prefix)) {
            Add-Failure "Credential-like token found in $relative."
            break
        }
    }
    foreach ($match in [regex]::Matches($text, $assignedCredential)) {
        $value = $match.Groups['value'].Value.Trim()
        if ($value -notmatch '(?i)(example|placeholder|your[_ -]|change[_ -]?me|replace|redacted|dummy|test|none|missing|<[^>]+>)') {
            Add-Failure "Suspicious credential assignment found in $relative."
            break
        }
    }
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Host "[FAIL] $failure" -ForegroundColor Red
    }
    exit 1
}

Write-Host 'Static checks passed: 38 unique skills, valid overlays, no hard-coded user paths or suspected secrets.'
