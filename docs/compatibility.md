# Compatibility

## Verified environment

| Component | Verified value |
| --- | --- |
| Operating system | Windows 11 x64 |
| Codex Store package | `OpenAI.Codex` `26.803.10989.0` |
| Desktop executable | `app\ChatGPT.exe` |
| Bundled CLI/app-server | `app\resources\codex.exe` |
| Classic shell | Windows PowerShell `5.1.19041.7663` |
| Modern shell | PowerShell `7.6.4` |
| Browsers discovered | Chrome, Brave, Edge, Firefox |
| Real-system checks | Store discovery, signature, CLI auth isolation, doctor |
| Fake-runtime checks | staging, registry, lifecycle, cleanup, install/uninstall |

The earlier local proof of concept verified Primary plus one managed desktop
instance simultaneously. The public implementation supports any number of
registered profiles, with automated fake-runtime coverage for multiple profiles.

## Shell behavior

`codex-profiles.cmd` prefers `pwsh.exe` and falls back to the inbox
`powershell.exe`. PowerShell 7 delegates Microsoft Store package discovery to a
small Windows PowerShell helper because Appx cmdlets are not consistently
available in PowerShell Core.

Color uses `Write-Host -ForegroundColor`, which works in Windows Terminal and
classic conhost. Unicode spinners are enabled for UTF-8/Windows Terminal;
classic or redirected output falls back to ASCII and no animation.

## Version policy

Executable names and package layouts are discovered and recorded per version.
Unknown layouts fail closed. Preview releases list exact real Store versions
tested; a successful signature and CLI validation does not silently declare an
unknown desktop release fully compatible.

Windows 10, Windows 11 ARM64, non-Store installations, and multiple interactive
Windows user sessions are not yet verified.
