# Authentication

Each managed profile sets `CODEX_HOME` before invoking the Codex CLI and forces
file-backed credential storage in its own `config.toml`.

Supported flows:

1. **Device code:** runs `codex login --device-auth`. This is beta and must be
   enabled by the user or workspace administrator.
2. **Browser:** runs the standard `codex login` callback flow.
3. **Import:** atomically copies an explicitly selected `auth.json`, verifies
   SHA-256, and refuses an occupied destination unless replacement is explicit.
4. **API key or access token:** accepts a hidden `SecureString` and pipes it to
   Codex through stdin. Secrets are not accepted as ordinary CLI arguments.
5. **Signed out:** launches isolated Codex Desktop and lets the user authenticate
   later.

The selected browser is recorded for user convenience. Codex controls the
actual browser invocation and may open the system-default browser; the manager
does not inspect or copy browser cookies, history, passwords, or profiles.

Authentication status is checked with `codex login status`. Diagnostic objects
contain only a boolean result and exit code, never the command's account text or
credential contents.
