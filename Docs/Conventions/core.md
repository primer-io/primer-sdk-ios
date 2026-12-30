# Core conventions

The rules in `.claude/rules/core.md` apply to every change in this repository.

## Rules

### C1: Leave the SDK version file to releases

Why: `cz bump` writes the new version into `Sources/PrimerSDK/Classes/version.swift` and into every podspec in the repository root from the single `version` in `.cz.toml`, so the three always agree. A hand edit makes them disagree. By default, the value in `version.swift` is what the SDK sends in the `Primer-SDK-Version` request header and in analytics events, so a wrong value misreports the version a merchant runs.

### C2: Ship a bug fix with its tests

Why: A test that fails without the fix proves the fix works and stops the bug from coming back unnoticed. Danger only warns when no changed Swift file imports `XCTest`. It does not fail the pull request and does not check that the tests cover the fix, so the reviewer checks it.

### C3: Keep agent instructions in step with changes

Why: Agents and contributors read `CLAUDE.md` and the `.claude/rules/` files as true descriptions of the repository. The check in `Scripts/check_ai_files.py` catches a path or a glob that no longer exists, but it cannot tell that a command, a behavior or a config value they describe has changed. Updating them in the same pull request keeps them true for the next reader.
