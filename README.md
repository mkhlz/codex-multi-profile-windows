# Codex Profile Manager for Windows

Run multiple isolated Codex Desktop accounts simultaneously under one Windows
user. Your existing Microsoft Store installation remains the unmanaged Primary
account; every additional account receives separate Codex state, Electron data,
authentication, processes, and shortcuts.

> [!IMPORTANT]
> This is a community compatibility project, not an official OpenAI
> multi-profile feature. Preview releases support only explicitly tested Codex
> Store versions.

## Highlights

- Interactive, color-coded account dashboard with classic-console fallbacks
- Works from PowerShell 7, Windows Terminal, Windows PowerShell 5.1, and `cmd.exe`
- Device-code login, normal browser login, explicit session import, and signed-out setup
- Independent `CODEX_HOME`, SQLite state, Electron `--user-data-dir`, and process tree
- One verified local application copy per Store version, shared by all profiles
- Transactional runtime staging, version locks, profile locks, and launch rollback
- Profile-scoped stop, repair, removal, backup, shortcuts, update, and diagnostics
- Atomic registry/metadata writes and `-WhatIf` on mutating commands
- No OpenAI binaries or credentials are redistributed

## Install

Clone or download a release, then run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

Open a new terminal and start the dashboard:

```text
codex-profiles
```

The launcher prefers PowerShell 7 when installed and otherwise uses Windows
PowerShell 5.1. Set `CPM_ASCII=1` for ASCII-only output or
`CPM_NO_ANIMATION=1` to disable animations globally.

## Interactive dashboard

```text
================================================================
  CODEX PROFILE MANAGER FOR WINDOWS
  PowerShell 7.6.4 | C:\Users\User\AppData\Local\CodexProfileManager
================================================================

-- Environment --
[OK] Microsoft Store Codex 26.803.10989.0 (X64)
[OK] Primary or unmanaged Codex appears to be running.
[OK] Browsers: Google Chrome, Brave, Microsoft Edge
[i]  Managed profiles: 2; running: 1

-- Accounts --
  ACCOUNT              PROFILE ID         STATUS       RUNTIME
  ------------------------------------------------------------------
  Work                 work               RUNNING      26.803.10989.0
  Client A             client-a           READY        26.803.10989.0
```

The menu supports adding, launching, stopping, authenticating, repairing,
updating, removing, diagnosing, and creating shortcuts for accounts.

## Automation commands

```powershell
codex-profiles add -Name "Client A" -Auth device -CreateShortcut
codex-profiles list -Json
codex-profiles status client-a -Json
codex-profiles launch client-a
codex-profiles stop client-a -Force
codex-profiles login client-a -Auth browser
codex-profiles import client-a -Source C:\path\to\existing\codex-home
codex-profiles doctor client-a -Json
codex-profiles repair client-a -CreateShortcut
codex-profiles update
codex-profiles remove client-a -Force -KeepData
codex-profiles cleanup -Force
```

All mutating commands support `-WhatIf`. Use `-NoAnimation` for CI or captured
terminal output.

## Profile model

Manager state defaults to:

```text
%LOCALAPPDATA%\CodexProfileManager\
  profiles.json
  profiles\<id>\
    codex-home\
    electron-user-data\
    profile.json
    logs\
  versions\<store-version>\app\
  backups\
```

Credentials are never stored in `profiles.json`. Every managed `config.toml`
sets `cli_auth_credentials_store = "file"`, keeping `auth.json` inside its
profile-specific `CODEX_HOME`. The manager removes inherited fixed OpenAI,
Anthropic, and Codex token variables before login or launch.

Official OpenAI documentation describes `CODEX_HOME` and `CODEX_SQLITE_HOME`
as the supported Codex state locations, documents file-backed credential
storage, and describes `codex login --device-auth` as a beta option:

- [Codex environment variables](https://learn.chatgpt.com/docs/config-file/environment-variables)
- [Codex authentication](https://learn.chatgpt.com/docs/auth)

See [authentication](docs/authentication.md) and
[architecture](docs/architecture.md) for the complete boundary.

## Updates and rollback

`codex-profiles update` detects the current Store version, checks its signature,
copies it into a temporary version directory, validates the bundled CLI, and
atomically promotes it. Running profiles stay on their existing runtime. A
stopped profile moves on its next launch and retains its previous version for
rollback if the new desktop launch fails.

## Safety

- Primary is never modified, imported, stopped, repaired, or removed.
- Processes are matched through the exact profile Electron path.
- Profile removal requires `-Force` or an exact typed confirmation in the menu.
- Recursive removal rejects reparse points and broad Windows paths.
- Authentication contents, API keys, cookies, and device codes are never logged.
- Runtime copies come only from the current user's installed Store package.

Read [SECURITY.md](SECURITY.md) before changing authentication, process, update,
or removal behavior.

## Test

```powershell
# Dependency-free fake-runtime and lifecycle suite
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-CodexProfileManager.ps1
pwsh.exe -NoProfile -File .\tests\Test-CodexProfileManager.ps1

# Optional read-only checks against the locally installed Store package
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-RealSystemReadOnly.ps1
```

The automated suite covers both PowerShell editions, atomic registry behavior,
exact process matching, fake runtime staging, removal/backup, cleanup,
installation, uninstallation, JSON output, and `-WhatIf`.

## Uninstall

```powershell
# Remove program files and PATH entry; retain profiles
.\uninstall.ps1

# Also remove every managed profile, credential, runtime, log, and backup
.\uninstall.ps1 -RemoveData -Force
```

See [uninstalling](docs/uninstalling.md) for exact behavior.

## License

[GNU General Public License v3.0 (GPL-3.0)](LICENSE)
