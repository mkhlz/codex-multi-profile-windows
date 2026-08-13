# Security policy

## Supported versions

This project has not published a stable release. Security fixes currently land
on the default branch.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting feature when it is enabled
for this repository. Do not open a public issue containing authentication
files, access tokens, API keys, cookies, account identifiers, private task
content, or diagnostic archives that may contain those values.

## Security invariants

- Authentication contents are never printed, logged, stored in `profiles.json`,
  placed in shortcuts, or accepted as command-line arguments.
- Managed profiles use separate Codex and Electron state directories.
- File-backed credential storage is configured for every managed Codex home.
- The existing Primary profile is unmanaged and must not be changed implicitly.
- Processes will be matched by an exact profile-specific path, never by image
  name alone.
- Deletion targets must be canonical descendants of a manager-owned root.
- Shared runtimes will be immutable and versioned while in use.
- New runtimes will be staged and verified before promotion.
- Diagnostics report credential presence or login status, never token contents.

Until removal and update functionality has dedicated safety tests, those
features will remain unavailable rather than being implemented as broad file
or process operations.
