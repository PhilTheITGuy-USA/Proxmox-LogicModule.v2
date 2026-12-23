<#
.SYNOPSIS
    Imports the built suite (the release zip's modules\*.json, or the repository's dist\*.json) into a LogicMonitor portal, overwriting modules of the
    same name.

.DESCRIPTION
    Uses the community Logic.Monitor PowerShell module (PowerShell 7+, from the PowerShell
    Gallery): run Connect-LMAccount first, with a token whose role can Manage modules.

    It imports the PropertySources first, then the DataSources, then the TopologySource, so that
    each module finds what it depends on. Import-LMLogicModuleFromFile has no PropertySource type,
    so those go to the same import API through the module's own signing code. A module that
    fails is listed at the end, for the portal's own import.

    Nothing is preserved: every field comes from the build, thresholds and AppliesTo included.
    For a portal where users tune modules, pass -Preserve DATAPOINT_ALERT_THRESHOLDS, or one other
    field: Import-LMLogicModuleFromFile takes only one. import-modules.sh takes several. This is
    about changes made in the module itself: an import leaves thresholds set on a group or a
    resource alone, with or without it.

.EXAMPLE
    Connect-LMAccount -AccessId '<id>' -AccessKey '<key>' -AccountName '<portal>'
    .\tools\Import-Modules.ps1
#>
param(
    [string]$Dist = '',
    [string]$Preserve = ''
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'Logic.Monitor needs PowerShell 7 or later (pwsh).' }
Import-Module Logic.Monitor

if (-not $Dist) {
    # In the repository modules\ is source code, so only a folder without the build uses it.
    $root = Split-Path $PSScriptRoot -Parent
    $built = Test-Path (Join-Path $root 'build' 'build.py')
    $Dist = Join-Path $root ($built ? 'dist' : 'modules')
}
if (-not (Test-Path (Join-Path $Dist '*.json'))) { throw "No module files in $Dist. In the repository, run python build/build.py first." }

# What Import-LMLogicModuleFromFile does, for the type its -Type refuses. It runs inside the module,
# where the login and the signing code are; LogicMonitor signs the file, not the multipart body.
$importPropertySource = {
    [CmdletBinding()]
    param([string]$FilePath, [string]$Preserve)
    if (-not $Script:LMAuth.Valid) { throw 'Run Connect-LMAccount first' }
    $path = '/setting/propertyrules/importjson'
    $query = '?handleConflict=FORCE_OVERWRITE' + ($Preserve ? "&fieldsToPreserve=$Preserve" : '')
    $headers = New-LMHeader -Auth $Script:LMAuth -Method 'POST' -ResourcePath $path -Data (Get-Content -Path $FilePath -Raw)
    $uri = "https://$($Script:LMAuth.Portal).$(Get-LMPortalURI)$path$query"
    Invoke-LMRestMethod -CallerPSCmdlet $PSCmdlet -Uri $uri -Method 'POST' -Headers $headers[0] -WebSession $headers[1] -Form @{ file = Get-Item $FilePath }
}

# LogicMonitor's module type ids, as the build writes them, in the order to import them.
$types = [ordered]@{ '5' = 'propertyrules'; '0' = 'datasources'; '9' = 'topologysources' }
$modules = Get-ChildItem -Path $Dist -Filter '*.json' | Sort-Object Name | ForEach-Object {
    $module = Get-Content -Path $_.FullName -Raw | ConvertFrom-Json
    if ("$($module.type)" -notin $types.Keys) { throw "$($_.FullName) is not a built module" }
    [pscustomobject]@{ Name = $module.name; Type = $types["$($module.type)"]; Path = $_.FullName }
}

$failed = @()
foreach ($type in $types.Values) {
    foreach ($module in $modules | Where-Object Type -eq $type) {
        try {
            if ($type -eq 'propertyrules') {
                $reply = & (Get-Module Logic.Monitor) $importPropertySource -FilePath $module.Path -Preserve $Preserve -ErrorAction Stop
            } else {
                $arguments = @{ FilePath = $module.Path; Type = $type; Format = 'json'; HandleConflict = 'FORCE_OVERWRITE' }
                if ($Preserve) { $arguments.FieldsToPreserve = $Preserve }
                $reply = Import-LMLogicModuleFromFile @arguments -ErrorAction Stop
            }
            if (-not $reply) { throw 'LogicMonitor sent no answer' }
            Write-Host ('imported  {0,-16} {1}' -f $type, $module.Name)
        } catch {
            $failed += $module
            Write-Warning ('FAILED    {0}: {1}' -f $module.Name, $_.Exception.Message)
        }
    }
}

Write-Host ''
Write-Host "$(@($modules).Count - $failed.Count) imported, $($failed.Count) failed"
if ($failed) {
    Write-Host 'Import these by hand (Modules > My Module Toolbox > Add > Import from file):'
    $failed | ForEach-Object { Write-Host "  $($_.Path)" }
    exit 1
}
