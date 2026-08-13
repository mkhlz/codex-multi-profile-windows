# Contributing

Thank you for helping make Codex Profile Manager safer and easier to use.

## Development requirements

- Windows 11 for real Codex Desktop compatibility testing
- Windows PowerShell 5.1 for the supported script host
- No administrator privileges for normal test scenarios
- Pester 5 for the future full unit suite; the smoke test has no dependencies

## Before opening a pull request

1. Keep credentials, browser data, application binaries, and private Codex
   state out of the repository.
2. Run `tests\Test-CodexProfileManager.ps1` with Windows PowerShell 5.1 and
   PowerShell 7.
3. Add tests for every path, process, authentication, update, or removal change.
4. Document the exact Windows and Codex versions used for real-app testing.
5. Preserve `-WhatIf` support for mutating PowerShell functions.

## Implementation principles

- The interactive wizard collects choices; the module owns the behavior.
- Commands return objects. Formatting belongs in the CLI layer.
- Registry and metadata writes are atomic.
- Profile IDs are immutable, lowercase identifiers.
- Compatibility assumptions are isolated behind discovery adapters.
- Unknown Codex releases are not silently declared compatible.
