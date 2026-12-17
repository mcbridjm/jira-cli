<#
Links project-layer skills into this repo's .github/skills so Copilot discovers them.
Copilot only loads skills from <workspace>/.github/skills, so each folder in
<layer>/.github/skills gets a directory junction here. Safe to re-run.
Usage: .\setup.ps1 [-Layer eawm]
#>
param([string[]]$Layer = @('eawm'))

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$skillsDir = Join-Path $PSScriptRoot '.github\skills'
$exclude = Join-Path $PSScriptRoot '.git\info\exclude'

foreach ($name in $Layer) {
    $src = Join-Path $PSScriptRoot "$name\.github\skills"
    if (-not (Test-Path $src) -or -not (Get-ChildItem $src -ErrorAction SilentlyContinue)) {
        git submodule update --init $name
    }
    if (-not (Test-Path $src)) { Write-Warning "No skills found in $src"; continue }

    foreach ($skill in Get-ChildItem $src -Directory) {
        $link = Join-Path $skillsDir $skill.Name
        $existing = Get-Item $link -ErrorAction SilentlyContinue
        if ($existing -and $existing.LinkType -ne 'Junction') {
            Write-Warning "Skipping $($skill.Name): a real directory exists in .github\skills (base skill)."
            continue
        }
        if ($existing) { $existing.Delete() }
        New-Item -ItemType Junction -Path $link -Target $skill.FullName | Out-Null
        $entry = "/.github/skills/$($skill.Name)"
        if (-not (Select-String -Path $exclude -SimpleMatch -Pattern $entry -Quiet -ErrorAction SilentlyContinue)) {
            Add-Content -Path $exclude -Value $entry
        }
        Write-Host "Linked $($skill.Name) -> $($skill.FullName)"
    }
}
