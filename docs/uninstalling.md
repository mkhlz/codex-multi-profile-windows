# Uninstalling

Program files and manager data are deliberately separate.

```powershell
# Remove the installed command and user PATH entry only
.\uninstall.ps1

# Permanently remove all managed accounts and their credentials
.\uninstall.ps1 -RemoveData -Force
```

Without `-RemoveData`, the following remains recoverable:

```text
%LOCALAPPDATA%\CodexProfileManager
```

Removing data stops only registered managed process trees, validates the exact
targets, rejects reparse points, and then removes profiles, credentials,
runtimes, logs, and retained backups. It does not stop or remove Primary.
