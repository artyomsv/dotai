<#
.SYNOPSIS
  Links dotai content into each AI tool's home folder, as listed in links/*.links, and into each
  personal project listed in ~/.config/dotai/projects, as listed in links/*.project.

.DESCRIPTION
  Folders become junctions (no admin rights needed). Files become symbolic links, which need
  Windows Developer Mode (run "start ms-settings:developers" and turn it on); without it, file links are skipped
  and the existing file is left untouched.

  A manifest line is "<path in repo>  <link to create>  [files] [scoped]".
    files   The target becomes a real folder with one hard link per file of the source folder
            (no special rights). Claude Code skips symbolic links when it loads .claude/rules and
            .claude/agents; a hard link is a real file. Re-run after a pull: git writes a changed
            file anew, which detaches its hard link.
    scoped  Installed only on a machine without ~/.config/dotai/projects. With that file, the
            projects it lists get the content instead, through links/<tool>.project, whose lines
            name targets relative to each project root. A target inside a git repository is added
            to that repository's .git/info/exclude.

  Nothing is deleted: a real file or folder in the way is moved to ~/.dotai-backup/<timestamp>/.
  Safe to run again. -Uninstall removes only links that point into this repository and restores
  the newest backup.

.EXAMPLE
  ./scripts/install.ps1 -DryRun
  ./scripts/install.ps1
  ./scripts/install.ps1 -Tool codex
  ./scripts/install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [string[]]$Tool,
  [switch]$DryRun,
  [switch]$Uninstall,
  [string]$HomeDir = $HOME
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$failed = 0

function Normalize([string]$path) {
  if ($path.StartsWith('\??\')) { $path = $path.Substring(4) }
  return [IO.Path]::GetFullPath($path).TrimEnd([IO.Path]::DirectorySeparatorChar)
}

$projectsFile = Join-Path (Join-Path (Join-Path (Normalize $HomeDir) '.config') 'dotai') 'projects'
$scoped = Test-Path -LiteralPath $projectsFile -PathType Leaf

# Backups go to their own folder, never next to the target: a tool that loads every subfolder
# (like ~/.codex/skills) would otherwise load the backup as a second copy.
$backupRoot = Join-Path (Normalize $HomeDir) '.dotai-backup'
function BackupPath([string]$target, [string]$run) {
  $homePath = Normalize $HomeDir
  $relative = if ($target.StartsWith("$homePath$([IO.Path]::DirectorySeparatorChar)")) { $target.Substring($homePath.Length + 1) } else { $target -replace ':', '' }
  return Join-Path (Join-Path $backupRoot $run) $relative
}

function LinkTarget([string]$path) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item -or -not $item.LinkType -or $item.LinkType -eq 'HardLink') { return $null }
  $target = @($item.Target)[0]
  if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path $path) $target }
  return Normalize $target
}

function Act([string]$message, [scriptblock]$action) {
  if ($DryRun) { Write-Host "[dry-run] $message" } else { & $action; Write-Host $message }
}

function Backup([string]$path, [string]$note = '') {
  $saved = BackupPath $path $stamp
  Act "backup   $path -> $saved$note" {
    New-Item -ItemType Directory -Path (Split-Path $saved) -Force | Out-Null
    Move-Item -LiteralPath $path -Destination $saved
  }
}

function RestoreBackup([string]$target) {
  $runs = Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
  $backup = $runs | ForEach-Object { BackupPath $target $_.Name } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($backup) { Act "restored $target from $backup" { Move-Item -LiteralPath $backup -Destination $target } }
}

function GitExclude([string]$target) {
  $top = & git -C (Split-Path $target) rev-parse --show-toplevel 2>$null
  if (-not $top) { return }
  $top = Normalize $top
  if (-not $target.StartsWith("$top$([IO.Path]::DirectorySeparatorChar)")) { return }
  $rel = '/' + ($target.Substring($top.Length + 1) -replace '\\', '/')
  $exclude = Normalize (& git -C $top rev-parse --path-format=absolute --git-path info/exclude)
  if ((Test-Path -LiteralPath $exclude) -and ((Get-Content -LiteralPath $exclude) -contains $rel)) { return }
  Act "excluded $rel in $exclude" {
    New-Item -ItemType Directory -Path (Split-Path $exclude) -Force | Out-Null
    Add-Content -LiteralPath $exclude -Value $rel
  }
}

# A hard link has no pointer to follow, so two names are "the same" when their content is equal.
function SameContent([string]$a, [string]$b) {
  if (-not (Test-Path -LiteralPath $a -PathType Leaf) -or -not (Test-Path -LiteralPath $b -PathType Leaf)) { return $false }
  return (Get-FileHash -LiteralPath $a).Hash -eq (Get-FileHash -LiteralPath $b).Hash
}

function CanLinkFiles {
  $probe = Join-Path ([IO.Path]::GetTempPath()) "dotai-symlink-probe-$stamp"
  try {
    New-Item -ItemType SymbolicLink -Path $probe -Target $PSCommandPath -ErrorAction Stop | Out-Null
    Remove-Item -LiteralPath $probe -Force
    return $true
  } catch { return $false }
}
$canLinkFiles = CanLinkFiles

function InstallLink([string]$source, [string]$target) {
  $current = LinkTarget $target
  if ($current -eq $source) { Write-Host "ok       $target"; return }

  $isDir = (Get-Item -LiteralPath $source).PSIsContainer
  if (-not $isDir -and -not $canLinkFiles) {
    Write-Host "SKIPPED  $target (file links need Developer Mode: run 'start ms-settings:developers' and turn it on; existing file left as is)"
    $script:failed++
    return
  }

  if (Test-Path -LiteralPath $target) { Backup $target }
  elseif ($current) { Act "removed  $target (broken link)" { Remove-Item -LiteralPath $target -Force } }

  $parent = Split-Path $target
  if (-not (Test-Path -LiteralPath $parent)) { Act "mkdir    $parent" { New-Item -ItemType Directory -Path $parent | Out-Null } }
  $type = if ($isDir) { 'Junction' } else { 'SymbolicLink' }
  Act "linked   $target -> $source" { New-Item -ItemType $type -Path $target -Target $source | Out-Null }
}

function RemoveLink([string]$source, [string]$target, [bool]$quiet = $false) {
  $current = LinkTarget $target
  if ($current -ne $source) { if (-not $quiet) { Write-Host "skip     $target (not a dotai link)" }; return }
  Act "unlinked $target" {
    if ((Get-Item -LiteralPath $target -Force).PSIsContainer) { [IO.Directory]::Delete($target) }
    else { [IO.File]::Delete($target) }
  }
  RestoreBackup $target
}

function InstallFiles([string]$source, [string]$target) {
  $item = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
  if ($item -and ((LinkTarget $target) -or -not $item.PSIsContainer)) { Backup $target }
  if (-not (Test-Path -LiteralPath $target -PathType Container)) { Act "mkdir    $target" { New-Item -ItemType Directory -Path $target -Force | Out-Null } }
  $changed = $false
  foreach ($file in Get-ChildItem -LiteralPath $source -File) {
    $dst = Join-Path $target $file.Name
    if (SameContent $dst $file.FullName) { continue }
    if (Test-Path -LiteralPath $dst) { Backup $dst ' (stale)' }
    Act "hardlink $dst" { New-Item -ItemType HardLink -Path $dst -Target $file.FullName | Out-Null }
    $changed = $true
  }
  if (Test-Path -LiteralPath $target -PathType Container) {
    foreach ($item in Get-ChildItem -LiteralPath $target -Force) { # files the repository no longer has
      if (-not (Test-Path -LiteralPath (Join-Path $source $item.Name))) { Backup $item.FullName ' (gone from dotai)'; $changed = $true }
    }
  }
  if (-not $changed) { Write-Host "ok       $target" }
}

function RemoveFiles([string]$source, [string]$target, [bool]$quiet = $false) {
  if (-not (Test-Path -LiteralPath $target -PathType Container)) { if (-not $quiet) { Write-Host "skip     $target (missing)" }; return }
  foreach ($file in Get-ChildItem -LiteralPath $source -File) {
    $dst = Join-Path $target $file.Name
    if (SameContent $dst $file.FullName) { Act "unlinked $dst" { Remove-Item -LiteralPath $dst -Force } }
  }
  if (-not $DryRun -and -not (Get-ChildItem -LiteralPath $target -Force)) { Remove-Item -LiteralPath $target; Write-Host "removed  $target" }
  RestoreBackup $target
}

function ParseLine([string]$line) { # -> @{ Source; Target; Files; Scoped } or $null for a bad line
  $parts = $line -split '\s+'
  $entry = @{ Source = $parts[0]; Target = $parts[1]; Files = $false; Scoped = $false }
  if ($parts.Count -lt 2) { return $null }
  foreach ($flag in $parts | Select-Object -Skip 2) {
    if ($flag -eq 'files') { $entry.Files = $true }
    elseif ($flag -eq 'scoped') { $entry.Scoped = $true }
    else { return $null }
  }
  return $entry
}

function Apply($entry, [string]$source, [string]$target, [bool]$remove, [bool]$quiet = $false) {
  if ($remove) {
    if ($entry.Files) { RemoveFiles $source $target $quiet } else { RemoveLink $source $target $quiet }
    return
  }
  if (-not (Test-Path -LiteralPath $source)) { Write-Host "MISSING  $source"; $script:failed++; return }
  if ($entry.Files) { InstallFiles $source $target } else { InstallLink $source $target }
  GitExclude $target
}

function Selected([string]$tool) { return (-not $Tool) -or ($Tool -contains $tool) }

function ManifestLines([string]$path) {
  foreach ($line in Get-Content -LiteralPath $path) {
    $line = $line.Trim()
    if (-not $line -or $line.StartsWith('#')) { continue }
    $line
  }
}

foreach ($manifest in Get-ChildItem (Join-Path $repo 'links') -Filter '*.links') {
  if (-not (Selected $manifest.BaseName)) { continue }
  Write-Host "== $($manifest.BaseName)"
  foreach ($line in ManifestLines $manifest.FullName) {
    $entry = ParseLine $line
    if (-not $entry) { Write-Host "BAD LINE $line"; $failed++; continue }
    $source = Normalize (Join-Path $repo $entry.Source)
    $target = Normalize ($entry.Target -replace '^~', $HomeDir)
    if ($entry.Scoped -and $scoped -and -not $Uninstall) {
      # This machine scopes agentic content to listed projects: make sure no global copy remains.
      Apply $entry $source $target $true $true
      Write-Host "scoped   $target (projects in $projectsFile get it instead)"
      continue
    }
    Apply $entry $source $target ([bool]$Uninstall)
  }
}

foreach ($template in Get-ChildItem (Join-Path $repo 'links') -Filter '*.project') {
  if (-not (Selected $template.BaseName)) { continue }
  Write-Host "== $($template.BaseName) projects"
  if (-not $scoped) { Write-Host "none     (no $projectsFile)"; continue }
  foreach ($line in ManifestLines $projectsFile) {
    $project = Normalize ($line -replace '^~', $HomeDir)
    if (-not (Test-Path -LiteralPath $project -PathType Container)) { Write-Host "skip     $project (not on this machine)"; continue }
    foreach ($entryLine in ManifestLines $template.FullName) {
      $entry = ParseLine $entryLine
      if (-not $entry) { Write-Host "BAD LINE $entryLine"; $failed++; continue }
      Apply $entry (Normalize (Join-Path $repo $entry.Source)) (Normalize (Join-Path $project $entry.Target)) ([bool]$Uninstall)
    }
  }
}

if (-not $Uninstall -and -not $DryRun) { git -C $repo config core.hooksPath .githooks }
if ($failed) { Write-Host "$failed link(s) not created"; exit 1 }
exit 0
