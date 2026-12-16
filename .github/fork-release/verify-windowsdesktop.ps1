[CmdletBinding()]
param([Parameter(Mandatory)][string]$InputPackage)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$version = '8.0.1160'
$stage = (New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'windowsdesktop-input')).FullName
$scratch = (New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'verify-windowsdesktop')).FullName
$outputs = @(Get-ChildItem artifacts -Recurse -File | Where-Object { $_.FullName -notmatch '[\\/]obj[\\/]' })
function Hash([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Stage-File([string]$pattern) {
    $matches = @($outputs | Where-Object Name -Like $pattern)
    if (!$matches.Count -or @($matches | ForEach-Object { Hash $_.FullName } | Select-Object -Unique).Count -ne 1) {
        throw "Expected one unique output for $pattern"
    }
    $dest = Join-Path $stage $matches[0].Name
    Copy-Item -LiteralPath $matches[0].FullName -Destination $dest
    $dest
}
$archive = Stage-File "windowsdesktop-runtime-$version-win-x64.zip"
$runtime = Stage-File "Microsoft.WindowsDesktop.App.Runtime.win-x64.$version.nupkg"
$refs = Stage-File "Microsoft.WindowsDesktop.App.Ref.$version.nupkg"
$runtimeMsi = Stage-File "windowsdesktop-runtime-$version*-win-x64.msi"
$targetMsi = Stage-File "windowsdesktop-targeting-pack-$version*-win-x64.msi"
foreach ($item in @{zip=$archive;runtime=$runtime;refs=$refs;transport=$InputPackage}.GetEnumerator()) {
    [IO.Compression.ZipFile]::ExtractToDirectory($item.Value,(Join-Path $scratch $item.Key))
}
[xml]$transportSpec = Get-Content -Raw (Join-Path $scratch 'transport/Microsoft.Private.Winforms.nuspec')
$transportVersion = $transportSpec.package.metadata.version
$pin = if (Test-Path .github/fork-release/windows-candidate.json) {
    (Get-Content -Raw .github/fork-release/windows-candidate.json | ConvertFrom-Json).winforms
}
if ($transportSpec.package.metadata.id -ne 'Microsoft.Private.Winforms' -or
    ($pin -and $transportVersion -ne $pin.package_version)) {
    throw 'Unexpected WinForms transport package identity'
}
foreach ($pair in @{runtime='Microsoft.WindowsDesktop.App.Runtime.win-x64';refs='Microsoft.WindowsDesktop.App.Ref'}.GetEnumerator()) {
    $spec = Get-Item -LiteralPath (Join-Path $scratch "$($pair.Key)/$($pair.Value).nuspec")
    [xml]$xml = Get-Content -Raw $spec.FullName
    if ($xml.package.metadata.id -ne $pair.Value -or $xml.package.metadata.version -ne $version) {
        throw "Unexpected WindowsDesktop package identity: $($spec.Name)"
    }
}
$fw = Join-Path $scratch "zip/shared/Microsoft.WindowsDesktop.App/$version"
$config = (Get-Content -Raw (Join-Path $fw 'Microsoft.WindowsDesktop.App.runtimeconfig.json') | ConvertFrom-Json).runtimeOptions
if ($config.framework.name -ne 'Microsoft.NETCore.App' -or $config.framework.version -ne $version -or $config.rollForward -ne 'LatestPatch') {
    throw 'The packaged WindowsDesktop runtime must resolve the serviced Core runtime'
}
$forms = Join-Path $fw 'System.Windows.Forms.dll'
$runtimeLib = Join-Path $scratch 'runtime/runtimes/win-x64/lib/net8.0'
$identity = [Reflection.AssemblyName]::GetAssemblyName($forms)
if ($identity.Name -ne 'System.Windows.Forms' -or $identity.Version -ne [version]'8.0.0.0' -or
    [Convert]::ToHexString($identity.GetPublicKeyToken()) -ne 'B77A5C561934E089') {
    throw 'The packaged WinForms assembly does not retain its .NET 8 binding identity'
}
$fileVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($forms).FileVersion
if ($pin -and ($fileVersion -ne $pin.assembly_file_version -or
    ([version]$fileVersion).Major -ne 8 -or [version]$fileVersion -le [version]'8.0.3426.52208')) {
    throw "Unexpected WindowsDesktop WinForms file version $fileVersion"
}
if ((Hash $forms) -ne (Hash (Join-Path $runtimeLib 'System.Windows.Forms.dll'))) { throw 'WinForms runtime pack and archive disagree' }
$upstream = @(Get-ChildItem (Join-Path $scratch transport) -Recurse -Filter System.Windows.Forms.dll |
    Where-Object { $_.FullName -match '[\\/]lib[\\/]net8\.0[\\/]' })
if ($upstream.Count -ne 1) { throw 'Expected one System.Windows.Forms implementation in the input transport' }
$il = Join-Path $scratch 'il'
[void](New-Item -ItemType Directory $il)
Copy-Item .github/fork-release/VerifyWinFormsIL.cs (Join-Path $il Program.cs)
'<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework><ImplicitUsings>enable</ImplicitUsings><OutputType>Exe</OutputType></PropertyGroup></Project>' | Set-Content (Join-Path $il Verify.csproj)
'<configuration><packageSources><clear/></packageSources></configuration>' | Set-Content (Join-Path $il NuGet.config)
$bootstrap = (Resolve-Path .dotnet/dotnet.exe).Path
& $bootstrap run --project (Join-Path $il Verify.csproj) -- $upstream[0].FullName $forms
if ($LASTEXITCODE) { throw 'WinForms IL verification failed' }
function Expand-Msi([string]$path,[string]$name) {
    $target = Join-Path $scratch $name
    $process = Start-Process msiexec.exe -ArgumentList "/a `"$path`" /qn TARGETDIR=`"$target`"" -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Administrative extraction of $path failed: $($process.ExitCode)" }
    $target
}
function Check-ManagedFiles([string]$layout, [string]$msiDir) {
    $files = @(Get-ChildItem $layout -Recurse -File -Filter '*.dll')
    if (!$files.Count) { throw "No DLLs present in $layout" }
    $indexed = @{}
    foreach ($dll in (Get-ChildItem $msiDir -Recurse -File -Filter '*.dll')) {
        $indexed[(Hash $dll.FullName)] = $true
    }
    foreach ($file in $files) {
        if (!$indexed.ContainsKey((Hash $file.FullName))) { throw "$($file.FullName) differs from its MSI" }
    }
    $files.Count
}
$runtimeCount = Check-ManagedFiles $fw (Expand-Msi $runtimeMsi 'runtime-msi')
$targetCount = Check-ManagedFiles (Join-Path $scratch 'refs/ref/net8.0') (Expand-Msi $targetMsi 'target-msi')
$files = @(Get-ChildItem $stage -File | Sort-Object Name | ForEach-Object { @{file=$_.Name;bytes=$_.Length;sha256=(Hash $_.FullName)} })
$core = (Get-Content -Raw .github/fork-release/runtime-input.json | ConvertFrom-Json).runtime
$receipt = @{source=(git rev-parse HEAD);version=$version;winforms=$pin;runtime=$core;transport_version=$transportVersion;transport_sha256=(Hash $InputPackage);managed_sha256=(Hash $forms);managed_file_version=$fileVersion;files=$files;runtime_msi_dlls=$runtimeCount;targeting_msi_references=$targetCount}
$receipt | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $stage 'manifest.json') -Encoding utf8
$receipt | ConvertTo-Json -Depth 6
