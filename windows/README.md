# Aula F75 Max for Windows (preview)

WinUI 3 / .NET 10 desktop application for Windows 10 1809 and newer, targeting x64 and ARM64. Device compatibility, native packaging and installation still require validation on Windows. Do not test changes against irreplaceable keyboard settings. The editor saves local profiles, not a backup read from the board.

## Build

Use a Windows host with .NET 10 SDK, Windows SDK 10.0.26100 and Inno Setup 6.4 or newer. In PowerShell at the repository root:

```powershell
dotnet run --project windows/Tests
$arch = 'x64' # or arm64
dotnet publish windows/App/Aula.csproj -c Release -r win-$arch --self-contained -p:Version=0.1.0 -o windows/publish/$arch
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" "/DArch=$arch" /DVersion=0.1.0 windows/installer.iss
```

Run the executable from windows/dist. Choose current user for a local installation or all users for Program Files (requires elevation). Run the app as a regular user. Preferences are saved per account in %LOCALAPPDATA%\AulaF75MaxData. The installer includes the .NET and Windows App SDK runtimes. WebView2 and WebGL are optional for the offline Filament model. A native layout is provided as fallback. Controls follow the Windows language (Russian or English fallback). The bundled guide supports seven languages.

## Validation

- Run both architectures on Windows 10 1809, 22H2 and Windows 11. Check launch on a clean machine, both themes, keyboard navigation, scaling at 100/125/150%, tray exit and sleep/resume.
- With no device connected, open Help and cycle profiles. Test the optional Bluetooth percentage if Windows exposes it.
- Connect one standard ANSI board at a time. Check ordinary typing, change a reversible RGB effect and restore it on each transport. USB-C has priority. Check receiver battery, sleep, response and game mode. No configuration via Bluetooth.
- On a test keyboard only, verify base/Fn reassignment, on-screen macro recording and per-key colors. Applying a layer replaces all assignments on it. Applying macros also writes the entire local macro library.
- On USB-C verify clock, a photo and animated GIF, progress and recovery after a cable disconnect. Test factory reset last with disposable data.
- Check CPU, 3D GPU counters, memory and loopback audio. Verify stop restores the previous applied lighting or the selected local profile. Check a system without GPU counters.
- Smoke-test each installer, update and uninstall in both scopes. Test UAC cancellation, bad signature and loss of connectivity. Keep profile data across updates.

## Releases

CI builds both executables on Windows and smoke-tests the x64 installer. The release job attaches both files to tagged releases. For verified in-app upgrades configure the Actions variable AULA_WINDOWS_PUBLIC_KEY (base64 DER SubjectPublicKeyInfo for a dedicated RSA signing key) and secret AULA_WINDOWS_SIGNING_KEY (matching private PEM). Keep the private key out of the repo. The release runner signs SHA-256 digests using OpenSSL and verifies each detached .sig before uploading. This does not replace Authenticode signing. Without both settings manual packages can be built but in-app upgrade is unavailable. The app only accepts a newer matching release from the project repository with a detached signature. Install an initial trusted build containing the public key before using automatic checks.
