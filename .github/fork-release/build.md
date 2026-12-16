# WindowsDesktop input for the Windows x64 SDK

The WindowsDesktop workflow builds the runtime and targeting pack with the upstream shared-framework projects. It combines the recorded WinForms transport with the pinned Microsoft WPF and desktop support transports. The locally restored Core reference, runtime and Crossgen2 packages come from the runtime fork. The output requires Microsoft.NETCore.App 8.0.1160 and retains the .NET 8 WinForms assembly binding identity.

The pinned WinForms transport records its exact original package version and Win32 file version. The final WindowsDesktop runtime, targeting pack and installers use `8.0.1160`. The packaged WinForms DLL retains its .NET 8 CLR binding identity and the servicing file version from the pinned input.

A pull request without `windows-candidate.json` exercises the verifier with Microsoft's baseline WinForms transport. That mode does not produce a candidate artifact. A candidate run validates the pinned WinForms Actions artifact, source receipt, original package ID and package hash. It compares all managed IL methods of `DataObject.DataStore` and the module MVID before and after ReadyToRun compilation. It also administratively extracts both MSIs and matches the runtime and targeting assemblies to the corresponding ZIP and reference pack.

The installer consumes `windowsdesktop-input-<attempt>`. It includes the Windows x64 runtime ZIP and MSI, targeting pack MSI, original runtime and reference NuGet packages, and `manifest.json` with file hashes and exact component inputs. The workflow writes only a GitHub Actions artifact.
