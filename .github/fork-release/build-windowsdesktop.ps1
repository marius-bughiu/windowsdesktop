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
    "/p:MicrosoftNETCoreAppRefVersion=$version", '/p:RepositoryType=git',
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
    $transportVersion = "${version}-dev"
    $package = Get-Item -LiteralPath (Join-Path $inputRoot "Microsoft.Private.Winforms.$transportVersion.nupkg")
    $sourcePin = (Get-Content -Raw .github/fork-release/windows-candidate.json | ConvertFrom-Json).winforms
    $receipt = Get-Content -Raw (Join-Path $inputRoot 'receipt.json') | ConvertFrom-Json
    $hash = (Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($receipt.repository -ne 'marius-bughiu/winforms' -or $receipt.source_commit -ne $sourcePin.source -or
        $receipt.version -ne $transportVersion -or $receipt.file -ne $package.Name -or $receipt.sha256 -ne $hash) {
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
if (!$serviced) {
    $assetsFile = Get-ChildItem artifacts/obj/Microsoft.WindowsDesktop.App.Runtime -Recurse -Filter project.assets.json | Select-Object -First 1
    $assets = Get-Content -Raw $assetsFile.FullName | ConvertFrom-Json -AsHashtable
    $transport = $assets.libraries.GetEnumerator() | Where-Object Key -Like 'Microsoft.Private.Winforms/*'
    $id, $baseline = $transport.Key.ToLowerInvariant().Split('/')
    $package = $assets.packageFolders.Keys | ForEach-Object {
        Get-Item -LiteralPath (Join-Path $_ "$id/$baseline/$id.$baseline.nupkg") -ErrorAction SilentlyContinue
    } | Select-Object -First 1
}
& ./.github/fork-release/verify-windowsdesktop.ps1 -InputPackage $package.FullName
