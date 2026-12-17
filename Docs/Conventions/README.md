# Conventions

The rules for this repository are in `.claude/rules/`. Each rule is one short line with an ID, written so that a reviewer can check it in a diff. This folder holds what does not belong in a rule line: the reason for each rule, and examples.

A rule file can end with a Preferences section. It holds conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. They have no ID, and no automated gate depends on them.

Rules apply to code that a change adds or edits. Code that a change does not touch stays as it is.

## Rule files

| Prefix | Rule file | Applies to |
| --- | --- | --- |
| C | `.claude/rules/core.md` | every change |
| G | `.claude/rules/git.md` | commits and pull requests |
| S | `.claude/rules/swift.md` | Swift under `Sources/`, `Modules/`, `Tests/` and `Debug App/` |
| A | `.claude/rules/architecture.md` | SDK Swift under `Sources/` and `Modules/`, the `Package*.swift` manifests and the podspecs |
| T | `.claude/rules/testing.md` | `Tests/`, `Modules/*/Tests/` and `Debug App/Tests/` |
| L | `.claude/rules/localization.md` | `.strings` files |
| W | `.claude/rules/rule-authoring.md` | the rule files, these pages and `CLAUDE.md` |

The prefixes CC and AX belong to two rule files that exist only on the `bn/feature/checkout-components` branch.

Each rule file has a page with the same file name in this folder, for example `Docs/Conventions/swift.md`. The page gives the reason for each rule under a heading that starts with the rule's ID.

An ID is the prefix plus a number, for example `S7`. An ID is never given to a second rule.

## Tooling-owned conventions

A tool already enforces these, so they have no rule line. The tool config is the source.

| Convention | Tool and rule |
| --- | --- |
| No `return` in a single-expression body | SwiftFormat `redundantReturn` |
| `isEmpty` instead of comparing `count` with zero | SwiftFormat `isEmpty` |
| No `internal` keyword | SwiftFormat `redundantInternal` |
| Pull request title starts with a Conventional Commits type | Danger, fails the pull request |

The SwiftFormat rules are listed in `BuildTools/.swiftformat`. The SwiftLint rules are in `Debug App/.swiftlint.yml`. The Danger checks are in `Dangerfile.swift`.

## Retired IDs

A removed rule keeps its ID in this table, so the ID is not used again.

| ID | Rule, in short | Removed in |
| --- | --- | --- |
| none yet | | |
