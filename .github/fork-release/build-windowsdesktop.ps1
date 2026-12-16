[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$inputRoot = Join-Path $env:RUNNER_TEMP 'winforms-input'
$serviced = Test-Path .github/fork-release/windows-candidate.json
$version = '8.0.1160'
$options = @('-ci', '-pack', '-configuration', 'Release', '/p:TargetArchitecture=x64',
    '/p:RuntimeIdentifiers=win-x64', '/p:InstallerRuntimeIdentifiers=win-x64',
    '/p:GenerateVSInsertionPackages=false', '/p:DotNetUseShippingVersions=true',
    "/p:Version=$version", "/p:PackageVersion=$version", '/p:PatchVersion=1160',
    "/p:MicrosoftNETCoreAppRefVersion=$version", "/p:RuntimeFrameworkVersion=$version", '/p:RepositoryType=git',
    '/p:RepositoryUrl=https://github.com/marius-bughiu/windowsdesktop',
    "/p:RepositoryCommit=$(git rev-parse HEAD)", "/p:SourceRevisionId=$(git rev-parse HEAD)")
[xml]$config = Get-Content -Raw NuGet.config
function Add-LocalFeed([string]$name, [string]$path) {
    $source = $config.CreateElement('add')
    $source.SetAttribute('key', $name)
    $source.SetAttribute('value', $path)
    $config.configuration.packageSources.AppendChild($source) | Out-Null
}
Add-LocalFeed 'forever-core-runtime' (Join-Path $env:RUNNER_TEMP 'desktop-core-input/packages')
if ($serviced) {
    $sourcePin = (Get-Content -Raw .github/fork-release/windows-candidate.json | ConvertFrom-Json).winforms
    $transportVersion = $sourcePin.package_version
    $package = Get-Item -LiteralPath (Join-Path $inputRoot "Microsoft.Private.Winforms.$transportVersion.nupkg")
    $receipt = Get-Content -Raw (Join-Path $inputRoot 'receipt.json') | ConvertFrom-Json
    $hash = (Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($receipt.repository -ne 'marius-bughiu/winforms' -or $receipt.source_commit -ne $sourcePin.source -or
        $receipt.version -ne $transportVersion -or $receipt.file -ne $package.Name -or $receipt.sha256 -ne $hash -or
        $receipt.assembly_version -ne '8.0.0.0' -or $receipt.file_version -ne $sourcePin.assembly_file_version) {
        throw 'WinForms package does not match the reviewed transport source, version and hash'
    }
    Add-LocalFeed 'forever-winforms' $inputRoot
    $options += "/p:MicrosoftPrivateWinformsVersion=$transportVersion"
}
$config.Save((Join-Path (Get-Location) 'NuGet.config'))
foreach ($kind in @('Runtime', 'Ref')) {
    $project = "src/windowsdesktop/src/sfx/Microsoft.WindowsDesktop.App.$kind.sfxproj"
    & .\build.cmd @options -projects $project
    if ($LASTEXITCODE) { throw "WindowsDesktop $kind package build failed with $LASTEXITCODE" }
}
Get-ChildItem artifacts -Recurse -File | Where-Object {
    $_.Extension -in @('.msi', '.zip', '.nupkg') -and $_.FullName -notmatch '[\\/]obj[\\/]'
} | Select-Object -ExpandProperty FullName
$assetsFile = Get-ChildItem artifacts/obj/Microsoft.WindowsDesktop.App.Runtime -Recurse -Filter project.assets.json | Select-Object -First 1
$assets = Get-Content -Raw $assetsFile.FullName | ConvertFrom-Json -AsHashtable
foreach ($id in @('Microsoft.NETCore.App.Ref', 'Microsoft.NETCore.App.Runtime.win-x64', 'Microsoft.NETCore.App.Crossgen2.win-x64')) {
    $name = "$id.$version.nupkg"
    $inputPack = Join-Path $env:RUNNER_TEMP "desktop-core-input/packages/$name"
    $cachePath = "$id/$version/$name".ToLowerInvariant()
    $restored = $assets.packageFolders.Keys | ForEach-Object {
        Get-Item -LiteralPath (Join-Path $_ $cachePath) -ErrorAction SilentlyContinue
    } | Select-Object -First 1
    if (!$restored -or (Get-FileHash -LiteralPath $restored.FullName).Hash -ne (Get-FileHash -LiteralPath $inputPack).Hash) {
        throw "The restored $id differs from the reviewed local runtime build"
    }
    Write-Host "Verified restored $name against the pinned runtime artifact"
}
if (!$serviced) {
    $transport = $assets.libraries.GetEnumerator() | Where-Object Key -Like 'Microsoft.Private.Winforms/*'
    $id, $baseline = $transport.Key.ToLowerInvariant().Split('/')
    $package = $assets.packageFolders.Keys | ForEach-Object {
        Get-Item -LiteralPath (Join-Path $_ "$id/$baseline/$id.$baseline.nupkg") -ErrorAction SilentlyContinue
    } | Select-Object -First 1
}
& ./.github/fork-release/verify-windowsdesktop.ps1 -InputPackage $package.FullName
