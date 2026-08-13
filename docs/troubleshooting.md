# Troubleshooting

## Run doctor

```powershell
codex-profiles doctor
codex-profiles doctor work -Json
```

Doctor is read-only. Repair is separate and profile-scoped:

```powershell
codex-profiles repair work -WhatIf
codex-profiles repair work -CreateShortcut
```

## Device login is unavailable

Device code login is beta and can be disabled by personal security or workspace
settings. Use normal browser login instead:

```powershell
codex-profiles login work -Auth browser
```

## Store package is not detected

Confirm Codex is installed for the current Windows user. PowerShell 7 uses the
bundled Windows PowerShell helper automatically. The current preview supports
the Microsoft Store package named `OpenAI.Codex`.

## Runtime copy fails

The manager requires enough free space for the installed application plus a
500 MB safety margin. It uses `robocopy` with junction traversal disabled and
leaves existing working runtimes untouched after a failed staging attempt.

## Plain output

```powershell
$env:CPM_ASCII = '1'
$env:CPM_NO_ANIMATION = '1'
codex-profiles
```

Commands also accept `-NoAnimation`; structured automation should use `-Json`.
