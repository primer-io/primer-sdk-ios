# Core rules

These rules apply to every change in this repository.

- **C1** Do not hand-edit `Sources/PrimerSDK/Classes/version.swift`. The release workflow `.github/workflows/create-release.yml` runs `cz bump` and rewrites it from `.cz.toml` in the release pull request.
- **C2** Add or update unit tests that cover the corrected behavior in the same pull request as a bug fix.
- **C3** When a pull request changes code, commands or config that a `CLAUDE.md` or a `.claude/rules/` file describes, update that file in the same pull request. This applies to every pull request, so the files do not go stale.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Check for an existing utility, helper or extension before you add a new one.
