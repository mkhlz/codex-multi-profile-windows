# Architecture

## Product boundary

The user's existing Microsoft Store Codex installation is discovered as
Primary and remains unmanaged. Additional accounts are manager-owned profiles.

Every managed profile has unique state:

```text
%LOCALAPPDATA%\CodexProfileManager\profiles\<id>\codex-home
%LOCALAPPDATA%\CodexProfileManager\profiles\<id>\electron-user-data
%LOCALAPPDATA%\CodexProfileManager\profiles\<id>\profile.json
```

The central `profiles.json` registry contains public metadata only. Credentials
remain in the profile's Codex home and are excluded from diagnostic output.

## Terminology

A manager profile is a complete local state boundary for an account. It is not
the same as Codex's built-in named configuration profiles, which select config
layers but do not provide complete authentication and Electron isolation.

## Planned runtime model

Application files will be copied once per detected Store version:

```text
%LOCALAPPDATA%\CodexProfileManager\versions\<version>\app
```

At launch, the manager will provide the profile-specific `CODEX_HOME` and
`CODEX_SQLITE_HOME` before starting the copied desktop application. Electron
will receive the matching `--user-data-dir` argument.

Runtime copies are immutable. Updates stage a new version beside the old one,
validate it with a temporary profile, and move stopped profiles on their next
launch. A running profile is never modified in place.

## Components

- **Safety:** canonical path validation, atomic writes, redaction, and locks.
- **Registry:** schema-versioned public profile metadata.
- **Profiles:** immutable identifiers and profile directory lifecycle.
- **Discovery:** Store package, executable, browser, and process adapters.
- **Authentication:** isolated login, status, and explicit credential import.
- **Runtime:** transactional application staging and rollback.
- **Processes:** profile-scoped launch, detection, and shutdown.
- **Wizard:** interactive presentation over the same module functions as CLI.

## Concurrency

The registry uses a manager-root-specific named mutex. Future launch behavior
will use one mutex per profile and one mutex per runtime version. Different
profiles must remain independently launchable.

## Implemented lifecycle

1. Atomic registry and immutable profile IDs.
2. Store, browser, executable, signature, and process discovery.
3. Transactional versioned runtime staging with CLI validation.
4. Isolated authentication and desktop launch.
5. Profile-scoped stop, shortcuts, doctor, repair, update, rollback, and removal.
6. Install, PATH shim, retained-data uninstall, and complete uninstall.

Real desktop compatibility remains version-gated even though the lifecycle is
implemented. The fake runtime verifies manager behavior without redistributing
or launching OpenAI application binaries in CI.
