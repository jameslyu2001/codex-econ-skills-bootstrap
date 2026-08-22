[CmdletBinding()]
param(
    [string]$TargetRoot,
    [switch]$DryRun,
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifestPath = Join-Path $repoRoot 'manifests\skills.lock.json'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$temporaryRoot = $null
$backupRoot = $null
$installedTargets = New-Object System.Collections.Generic.List[string]
$replacedTargets = New-Object System.Collections.Generic.List[object]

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

function Get-SafeChildPath {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        throw "Manifest path must be relative: $RelativePath"
    }

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $rootFull $RelativePath))
    $prefix = $rootFull + [System.IO.Path]::DirectorySeparatorChar
    if (-not $candidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Manifest path escapes its root: $RelativePath"
    }
    return $candidate
}

function Assert-Manifest {
    param($Manifest)

    if ($Manifest.schema_version -ne 1) {
        throw "Unsupported manifest schema: $($Manifest.schema_version)"
    }

    $skills = @($Manifest.skills)
    if ($skills.Count -ne 38) {
        throw "Manifest must contain exactly 38 skills; found $($skills.Count)."
    }

    $seenNames = @{}
    foreach ($skill in $skills) {
        $name = [string]$skill.name
        if ($name -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
            throw "Invalid target skill name: $name"
        }
        $nameKey = $name.ToLowerInvariant()
        if ($seenNames.ContainsKey($nameKey)) {
            throw "Duplicate target skill name: $name"
        }
        $seenNames[$nameKey] = $true

        if (-not $Manifest.upstreams.PSObject.Properties.Name.Contains([string]$skill.upstream)) {
            throw "Unknown upstream '$($skill.upstream)' for $name."
        }
        $upstream = $Manifest.upstreams.([string]$skill.upstream)
        if ([string]$upstream.commit -notmatch '^[0-9a-fA-F]{40}$') {
            throw "Upstream '$($skill.upstream)' is not pinned to a full commit."
        }
        if ([string]$upstream.repository -notmatch '^https://github\.com/[^/]+/[^/]+(?:\.git)?$') {
            throw "Unsupported repository URL for '$($skill.upstream)'."
        }
        if (-not [string]$upstream.license_spdx -or -not [string]$upstream.license_status) {
            throw "License metadata is incomplete for '$($skill.upstream)'."
        }

        [void](Get-SafeChildPath -Root $repoRoot -RelativePath ([string]$skill.source_path))
        $mode = [string]$skill.install_mode
        if ($mode -notin @('upstream-fetch', 'copy-skill', 'original-overlay', 'overlay')) {
            throw "Unsupported install_mode '$mode' for $name."
        }
        if ($mode -in @('original-overlay', 'overlay')) {
            if (-not $skill.PSObject.Properties.Name.Contains('overlay_path')) {
                throw "Overlay path is missing for $name."
            }
            $overlay = Get-SafeChildPath -Root $repoRoot -RelativePath ([string]$skill.overlay_path)
            if (-not (Test-Path -LiteralPath $overlay -PathType Container)) {
                throw "Overlay directory not found for ${name}: $overlay"
            }
            if (-not (Test-Path -LiteralPath (Join-Path $overlay 'SKILL.md') -PathType Leaf)) {
                throw "Overlay for $name does not contain SKILL.md."
            }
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
                    throw "Invalid reference_files entry for $name."
                }
                [void](Get-SafeChildPath -Root $repoRoot -RelativePath $referenceSource)
                $candidateRoot = Join-Path $repoRoot '.reference-path-check'
                $referencesRoot = Join-Path $candidateRoot 'references'
                $destination = Get-SafeChildPath -Root $candidateRoot -RelativePath $referenceTarget
                $referencesPrefix = [System.IO.Path]::GetFullPath($referencesRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
                if (-not $destination.StartsWith($referencesPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw "Reference target must be inside references/ for ${name}: $referenceTarget"
                }
            }
        }
    }
}

function Invoke-Git {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $output = & git @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $message = $output -join [Environment]::NewLine

    # Some Windows Git installations cannot obtain credentials for the
    # Schannel TLS backend even when cloning public repositories.
    if ($exitCode -ne 0 -and $message -match '(?i)(schannel.*SEC_E_NO_CREDENTIALS|AcquireCredentialsHandle failed)') {
        Write-Warning 'Git Schannel could not obtain credentials; retrying with the OpenSSL TLS backend.'
        $output = & git -c http.sslBackend=openssl @Arguments 2>&1
        $exitCode = $LASTEXITCODE
        $message = $output -join [Environment]::NewLine
    }

    if ($exitCode -ne 0) {
        throw "git failed: $message"
    }
    return @($output)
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

function Convert-ToInstalledSkill {
    param(
        [Parameter(Mandatory = $true)][string]$SkillFile,
        [Parameter(Mandatory = $true)][string]$TargetName,
        [Parameter(Mandatory = $true)]$Upstream,
        [Parameter(Mandatory = $true)][string]$SourcePath
    )

    $text = [System.IO.File]::ReadAllText($SkillFile)
    $frontMatter = [regex]::Match($text, '\A---\r?\n(?<body>.*?)\r?\n---(?<ending>\r?\n|$)', 'Singleline')
    if (-not $frontMatter.Success) {
        throw "Upstream skill has no YAML front matter: $SkillFile"
    }

    $body = $frontMatter.Groups['body'].Value
    $namePattern = '(?m)^\s*name\s*:\s*.*$'
    if ([regex]::IsMatch($body, $namePattern)) {
        $body = [regex]::Replace($body, $namePattern, "name: $TargetName", 1)
    }
    else {
        $body = "name: $TargetName`n$body"
    }

    $sourceLabel = "Source: $([string]$Upstream.repository) at $([string]$Upstream.commit) ($SourcePath)."
    $blockDescriptionPattern = '(?ms)^[ \t]*description\s*:\s*[>|][+-]?\s*\r?\n(?<content>(?:(?:[ \t]+)[^\r\n]*(?:\r?\n|$))*)'
    $blockDescriptionMatch = [regex]::Match($body, $blockDescriptionPattern)
    $descriptionPattern = '(?m)^\s*description\s*:\s*(?<value>.*)$'
    $descriptionMatch = [regex]::Match($body, $descriptionPattern)
    if ($blockDescriptionMatch.Success) {
        $descriptionValue = (($blockDescriptionMatch.Groups['content'].Value -split '\r?\n' |
                    ForEach-Object { $_.Trim() } |
                    Where-Object { $_ }) -join ' ')
        $combined = ($sourceLabel + ' ' + $descriptionValue).Trim()
        $yamlDescription = "description: '" + $combined.Replace("'", "''") + "'"
        $replacement = $yamlDescription
        if ($blockDescriptionMatch.Value.EndsWith("`n")) {
            $replacement += "`n"
        }
        $body = $body.Remove($blockDescriptionMatch.Index, $blockDescriptionMatch.Length).Insert($blockDescriptionMatch.Index, $replacement)
    }
    elseif ($descriptionMatch.Success) {
        $descriptionValue = $descriptionMatch.Groups['value'].Value.Trim()
        if (($descriptionValue.StartsWith('"') -and $descriptionValue.EndsWith('"')) -or
            ($descriptionValue.StartsWith("'") -and $descriptionValue.EndsWith("'"))) {
            $descriptionValue = $descriptionValue.Substring(1, $descriptionValue.Length - 2)
        }
        $combined = ($sourceLabel + ' ' + $descriptionValue).Trim()
        $yamlDescription = "description: '" + $combined.Replace("'", "''") + "'"
        $body = [regex]::Replace($body, $descriptionPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $yamlDescription }, 1)
    }
    else {
        $yamlDescription = "description: '" + $sourceLabel.Replace("'", "''") + "'"
        $nameLine = [regex]::Match($body, '(?m)^name\s*:.*$')
        $insertAt = $nameLine.Index + $nameLine.Length
        $body = $body.Insert($insertAt, "`n$yamlDescription")
    }

    $remaining = $text.Substring($frontMatter.Length)
    $updated = "---`n$body`n---`n" + $remaining.TrimStart("`r", "`n")
    [System.IO.File]::WriteAllText($SkillFile, $updated, $utf8NoBom)
}

function Copy-ReferenceFiles {
    param(
        [Parameter(Mandatory = $true)]$Skill,
        [Parameter(Mandatory = $true)][string]$UpstreamRoot,
        [Parameter(Mandatory = $true)][string]$CandidateRoot
    )

    if (-not $Skill.PSObject.Properties.Name.Contains('reference_files')) {
        return
    }

    $referencesRoot = Join-Path $CandidateRoot 'references'
    foreach ($reference in @($Skill.reference_files)) {
        if ($reference -is [string]) {
            $referenceSource = [string]$reference
            $referenceTarget = Join-Path 'references' (Split-Path -Leaf $referenceSource)
        }
        else {
            $referenceSource = [string]$reference.source_path
            if ($reference.PSObject.Properties.Name.Contains('target_path')) {
                $referenceTarget = [string]$reference.target_path
            }
            else {
                $referenceTarget = Join-Path 'references' (Split-Path -Leaf $referenceSource)
            }
        }

        if (-not $referenceSource -or -not $referenceTarget) {
            throw "Invalid reference_files entry for $($Skill.name)."
        }
        $source = Get-SafeChildPath -Root $UpstreamRoot -RelativePath $referenceSource
        if (-not (Test-Path -LiteralPath $source)) {
            throw "Reference source not found for $($Skill.name): $referenceSource"
        }
        $destination = Get-SafeChildPath -Root $CandidateRoot -RelativePath $referenceTarget
        $referencesPrefix = [System.IO.Path]::GetFullPath($referencesRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not $destination.StartsWith($referencesPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Reference target must be inside references/ for $($Skill.name): $referenceTarget"
        }
        $destinationParent = Split-Path -Parent $destination
        if (-not (Test-Path -LiteralPath $destinationParent -PathType Container)) {
            New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
        }
        Copy-Item -LiteralPath $source -Destination $destination -Recurse -Force
    }
}

function Get-DirectoryFingerprint {
    param([Parameter(Mandatory = $true)][string]$Path)

    $rootFull = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($item in @(Get-ChildItem -LiteralPath $rootFull -Recurse -Force | Sort-Object FullName)) {
        $relative = $item.FullName.Substring($rootFull.Length).TrimStart('\', '/').Replace('\', '/')
        if ($item.PSIsContainer) {
            $entries.Add("D`t$relative")
        }
        else {
            $fileHash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            $entries.Add("F`t$relative`t$fileHash")
        }
    }
    $payload = [string]::Join("`n", $entries)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($payload))
        return ([System.BitConverter]::ToString($digest)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

try {
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Manifest not found: $manifestPath"
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    Assert-Manifest -Manifest $manifest
    $resolvedTargetRoot = Get-InstallRoot -RequestedRoot $TargetRoot

    Write-Host "Target: $resolvedTargetRoot"
    Write-Host "Skills: 38"
    if ($DryRun) {
        foreach ($skill in @($manifest.skills)) {
            Write-Host "[DRY RUN] $($skill.name) <= $($skill.upstream):$($skill.source_path)"
        }
        Write-Host 'Dry run complete; no files were changed.'
        return
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw 'git is required but was not found on PATH.'
    }

    $temporaryRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('codex-skills-' + [guid]::NewGuid().ToString('N'))
    $upstreamsRoot = Join-Path $temporaryRoot 'upstreams'
    $candidatesRoot = Join-Path $temporaryRoot 'candidates'
    New-Item -ItemType Directory -Path $upstreamsRoot, $candidatesRoot -Force | Out-Null

    $upstreamPaths = @{}
    $requiredUpstreams = @($manifest.skills | ForEach-Object { [string]$_.upstream } | Sort-Object -Unique)
    foreach ($upstreamName in $requiredUpstreams) {
        $upstream = $manifest.upstreams.($upstreamName)
        $clonePath = Join-Path $upstreamsRoot $upstreamName
        Write-Host "Cloning $upstreamName at $($upstream.commit)..."
        [void](Invoke-Git -Arguments @('clone', '--no-checkout', '--quiet', [string]$upstream.repository, $clonePath))
        [void](Invoke-Git -Arguments @('-C', $clonePath, 'checkout', '--detach', '--quiet', [string]$upstream.commit))
        $head = ((Invoke-Git -Arguments @('-C', $clonePath, 'rev-parse', 'HEAD')) -join '').Trim()
        if ($head -ne [string]$upstream.commit) {
            throw "Pinned commit verification failed for $upstreamName."
        }
        $upstreamPaths[$upstreamName] = $clonePath
    }

    $candidatePaths = @{}
    foreach ($skill in @($manifest.skills)) {
        $name = [string]$skill.name
        $mode = [string]$skill.install_mode
        $upstream = $manifest.upstreams.([string]$skill.upstream)
        $upstreamRoot = [string]$upstreamPaths[[string]$skill.upstream]
        $candidate = Join-Path $candidatesRoot $name

        if ($mode -in @('original-overlay', 'overlay')) {
            $overlay = Get-SafeChildPath -Root $repoRoot -RelativePath ([string]$skill.overlay_path)
            Copy-Item -LiteralPath $overlay -Destination $candidate -Recurse -Force
            Copy-ReferenceFiles -Skill $skill -UpstreamRoot $upstreamRoot -CandidateRoot $candidate
        }
        else {
            $source = Get-SafeChildPath -Root $upstreamRoot -RelativePath ([string]$skill.source_path)
            if (Test-Path -LiteralPath $source -PathType Container) {
                Copy-Item -LiteralPath $source -Destination $candidate -Recurse -Force
            }
            elseif (Test-Path -LiteralPath $source -PathType Leaf) {
                New-Item -ItemType Directory -Path $candidate -Force | Out-Null
                Copy-Item -LiteralPath $source -Destination (Join-Path $candidate 'SKILL.md') -Force
            }
            else {
                throw "Source path not found for ${name}: $($skill.source_path)"
            }
            $skillFile = Join-Path $candidate 'SKILL.md'
            if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) {
                throw "Copied source for $name does not contain SKILL.md."
            }
            Convert-ToInstalledSkill -SkillFile $skillFile -TargetName $name -Upstream $upstream -SourcePath ([string]$skill.source_path)
            Copy-ReferenceFiles -Skill $skill -UpstreamRoot $upstreamRoot -CandidateRoot $candidate
        }

        $candidateSkillFile = Join-Path $candidate 'SKILL.md'
        $actualName = Get-FrontMatterName -Path $candidateSkillFile
        if ($actualName -ne $name) {
            throw "Candidate front matter mismatch for ${name}: '$actualName'."
        }
        $candidatePaths[$name] = $candidate
    }

    $actions = New-Object System.Collections.Generic.List[object]
    foreach ($skill in @($manifest.skills)) {
        $name = [string]$skill.name
        $target = Join-Path $resolvedTargetRoot $name
        $candidate = [string]$candidatePaths[$name]
        $action = 'Install'

        if (Test-Path -LiteralPath $target) {
            if (-not (Test-Path -LiteralPath $target -PathType Container)) {
                throw "Target exists and is not a directory: $target"
            }
            if ((Get-DirectoryFingerprint -Path $target) -eq (Get-DirectoryFingerprint -Path $candidate)) {
                $action = 'Skip'
            }
            elseif (-not $Force) {
                throw "Target differs from the pinned skill: $target. Re-run with -Force to back it up and replace it."
            }
            else {
                $action = 'Replace'
            }
        }
        $actions.Add([pscustomobject]@{ Name = $name; Target = $target; Candidate = $candidate; Action = $action })
    }

    if (-not (Test-Path -LiteralPath $resolvedTargetRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $resolvedTargetRoot -Force | Out-Null
    }

    $replacements = @($actions | Where-Object { $_.Action -eq 'Replace' })
    if ($replacements.Count -gt 0) {
        $backupParent = Join-Path (Split-Path -Parent $resolvedTargetRoot) 'skill-backups'
        $backupRoot = Join-Path $backupParent ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
    }

    try {
        foreach ($action in $actions) {
            if ($action.Action -eq 'Skip') {
                Write-Host "[SKIP] $($action.Name) is already identical."
                continue
            }
            if ($action.Action -eq 'Replace') {
                $backupPath = Join-Path $backupRoot $action.Name
                Move-Item -LiteralPath $action.Target -Destination $backupPath
                $replacedTargets.Add([pscustomobject]@{ Target = $action.Target; Backup = $backupPath })
            }
            Move-Item -LiteralPath $action.Candidate -Destination $action.Target
            $installedTargets.Add([string]$action.Target)
            Write-Host "[$($action.Action.ToUpperInvariant())] $($action.Name)"
        }
    }
    catch {
        foreach ($installed in @($installedTargets)) {
            if (Test-Path -LiteralPath $installed) {
                Remove-Item -LiteralPath $installed -Recurse -Force
            }
        }
        foreach ($replaced in @($replacedTargets)) {
            if (Test-Path -LiteralPath $replaced.Backup) {
                Move-Item -LiteralPath $replaced.Backup -Destination $replaced.Target
            }
        }
        throw
    }

    Write-Host 'Installed 38 pinned Codex skills successfully.'
    if ($backupRoot) {
        Write-Host "Replaced skills were backed up to: $backupRoot"
    }
}
finally {
    if ($temporaryRoot -and (Test-Path -LiteralPath $temporaryRoot)) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}
