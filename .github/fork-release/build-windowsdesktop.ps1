[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$inputRoot = Join-Path $env:RUNNER_TEMP 'winforms-input'
$serviced = Test-Path .github/fork-release/windows-candidate.json
$version = if ($serviced) { '8.0.1160' } else { '8.0.34' }
$options = @('-ci', '-pack', '-configuration', 'Release', '/p:TargetArchitecture=x64',
    '/p:RuntimeIdentifiers=win-x64', '/p:InstallerRuntimeIdentifiers=win-x64',
    '/p:GenerateVSInsertionPackages=false', '/p:DotNetUseShippingVersions=true',
    "/p:Version=$version", "/p:PackageVersion=$version")
if ($serviced) {
    $package = Get-Item -LiteralPath (Join-Path $inputRoot 'Microsoft.Private.Winforms.8.0.1160.nupkg')
    [xml]$config = Get-Content -Raw NuGet.config
    $source = $config.CreateElement('add')
    $source.SetAttribute('key', 'forever-winforms')
    $source.SetAttribute('value', $inputRoot)
    $config.configuration.packageSources.AppendChild($source) | Out-Null
    $config.Save((Join-Path (Get-Location) 'NuGet.config'))
    $options += @('/p:PatchVersion=1160', '/p:MicrosoftPrivateWinformsVersion=8.0.1160')
}
foreach ($kind in @('Runtime', 'Ref')) {
    $project = "src/windowsdesktop/src/sfx/Microsoft.WindowsDesktop.App.$kind.sfxproj"
    & .\build.cmd @options -projects $project
    if ($LASTEXITCODE) { throw "WindowsDesktop $kind package build failed with $LASTEXITCODE" }
}
Get-ChildItem artifacts -Recurse -File | Where-Object {
    $_.Extension -in @('.msi', '.zip', '.nupkg') -and $_.FullName -notmatch '[\\/]obj[\\/]'
} | Select-Object -ExpandProperty FullName
if ($serviced) {
    & ./.github/fork-release/verify-windowsdesktop.ps1 -InputPackage $package.FullName
}
