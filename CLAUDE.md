# CLAUDE.md

Guidance for Claude Code and other AI agents working in this repo.

## What this is

Primer iOS SDK — Universal Checkout SDK for Primer's payment platform. iOS 15.0+,
Swift 5 language mode. This is the flagship iOS SDK.

See @PrimerSDK.podspec for the current version.

## Repo structure

The SDK is a modular codebase:

- `Modules/` — independently-scoped modules, each with its own podspec:
  - `PrimerFoundation`, `PrimerCore`, `PrimerNetworking`, `PrimerResources`,
    `PrimerUI`, `PrimerStepResolver`, `PrimerBDCCore`, `PrimerBDCEngine`, `PrimerBDCUI`
- `Sources/PrimerSDK/` — umbrella SDK (`Classes/` has `Core`, `Services`, `Data Models`,
  `User Interface`, `PCI`, `BackendDrivenCheckout`, `CheckoutComponents`,
  `Extensions & Utilities`, `Error Handler`, `Modules`)
- `Tests/` — unit/integration tests for the SDK
- `Debug App/` — example/host app used for manual + UI testing (bundle ID `com.primerapi.PrimerSDKExample`)
- `Package.swift` — the SPM manifest, which bundles Primer3DS. `Package.vanilla.swift` (no 3DS),
  `Package.3DS.swift`, `Package.Klarna.swift`, `Package.NolPay.swift`, `Package.Stripe.swift` (CI copies
  one over `Package.swift` for wrapper tests) and `Package.Development.swift` sit next to it.
  `Packages/` holds only a shared Xcode scheme, no manifest.
- Podspecs: `PrimerSDK.podspec` (umbrella) + one per module

**Release-managed — don't hand-edit:** `Sources/PrimerSDK/Classes/version.swift`, `s.version` in every
podspec, `version` in `.cz.toml` and `CHANGELOG.md`. Commitizen rewrites them in
`.github/workflows/create-release.yml`.

## Setup & run

Open `PrimerSDK.xcworkspace`. On first clone and after switching branches, install pods — `Pods/` is gitignored, so the build fails without it:

```bash
bundle install
cd "Debug App" && bundle exec pod install && cd ..
```

Find an available simulator, then build the Debug App. CI pins the simulator and iOS version in `fastlane/Fastfile` (today `iPhone 17 Pro`); match it locally when you can:

```bash
xcrun simctl list devices available

xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "Debug App" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  build
```

The Debug App has two projects. `Debug App` (CocoaPods) includes all five wrappers (3DS, Klarna, NolPay,
Stripe, iPay88) and is the build for QA, Appetize and wrapper flows. `Debug App SPM` builds without
`pod install` but has only 3DS: on SPM, PrimerSDK includes a wrapper only when its `Package.swift` declares
it. CI tests 3DS, Klarna, NolPay and Stripe on SPM with the `Package.<Wrapper>.swift` manifests (job
`optional-sdk-tests` in `.github/workflows/build-test-upload.yml`); iPay88 has no SPM manifest.

## Tests

Tests live in the root Swift package. On a pull request CI runs two schemes, `PrimerSDKTests`
(test plan `Debug App/Tests/UnitTestsTestPlan.xctestplan`) and `DebugAppTests`, through the lane
`test_sdk_and_debug_app` in `fastlane/Fastfile`. Run both before you call a change green.
The tests under `Modules/PrimerBDCUI/Tests` are in no test plan that CI runs.

```bash
# The two schemes that CI runs
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "PrimerSDKTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  test
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "DebugAppTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  test

# Single test class
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "PrimerSDKTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  -testPlan "UnitTestsTestPlan" \
  -only-testing:"Tests/SomeClassTests" \
  test

# Single Debug App test class: the scheme has its own test plan and target
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "DebugAppTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  -only-testing:"DebugAppTests/SomeClassTests" \
  test
```

## UI verification

For UI changes, build the Debug App, boot a simulator (`xcrun simctl boot`), install and launch
the app (bundle ID `com.primerapi.PrimerSDKExample`), navigate to the affected screen, and take
screenshots (`xcrun simctl io booted screenshot`) to verify visually.

## Acceptance gates

What CI runs on a pull request, and what each check does when it finds a problem:

| Check | Where | On a problem |
| --- | --- | --- |
| Pull request title starts with a Conventional Commits type (`release*` branches are exempt) | Danger, `Dangerfile.swift` | fails |
| Every `DemoKey` case backs exactly one demo, when the CheckoutComponents demos change | Danger | fails |
| SwiftLint on changed Swift files outside `Tests/` and `Debug App/`, config `Debug App/.swiftlint.yml` | Danger | comments inline |
| No changed file imports `XCTest`; more than 600 changed lines; draft or WIP title; no assignee; an accessibility identifier with no call site | Danger | warns |
| SwiftFormat `--lint` on changed Swift files, config `BuildTools/.swiftformat` | `.github/workflows/code-quality.yml` | fails |
| Unit tests, both schemes, when a Swift file changed | `.github/workflows/build-test-upload.yml` | fails |
| Translations: every key the pull request adds or changes is in every locale file of its catalog, non-empty, with the English placeholders | `.github/workflows/check-translations.yml`, `Scripts/check_translations.py` | fails |
| AI files: every path and glob in `CLAUDE.md`, the rule files and `Docs/Conventions/` exists, rule IDs are unique, shared files match `master` | `.github/workflows/check-ai-files.yml`, `Scripts/check_ai_files.py` | fails |
| SonarCloud analysis | `.github/workflows/build-test-upload.yml` | reports on the pull request |

Which of these checks GitHub requires before a merge is a branch setting, not a file in this repo.

Run the same checks on the files you changed before you commit. Pass file paths: without them
SwiftLint lints all of `Sources/`, and `--fix` rewrites it.

```bash
swiftformat --config BuildTools/.swiftformat <changed .swift files>
swiftformat --lint --config BuildTools/.swiftformat <changed .swift files>
swiftlint lint --config "Debug App/.swiftlint.yml" <changed .swift files>
python3 Scripts/check_translations.py --base "$(git merge-base origin/bn/feature/checkout-components HEAD)" \
  --exclude 'Debug App/**'
python3 Scripts/check_ai_files.py
```

The files in `.claude/shared-files.txt` are the same on `master` and on this branch. Change them on
`master` first; the regular merge brings them here.

## Conventions & guardrails

- **Read the implementation before you say how code behaves.** A comment, a name or a doc file such as
  `API_REFERENCE.md` can be out of date. Open the code that runs, and do not conclude behavior from a
  comment alone.
- **Commits**: sentence-case, imperative subjects (~50 chars), ~72 char body lines; prioritize clarity
  over strict limits: `fix: Add retry logic for polling`.
- **PRs** use `.github/pull_request_template.md` and name the Jira ticket. The title becomes the
  changelog line, so write it for merchants.
- **Prereleases**: while the version is a `3.0.0-beta` prerelease, do not mark a change with `!` or
  `BREAKING CHANGE:`.
- **Access control**: `public` for merchant API, and never the `internal` keyword. API that crosses
  module boundaries is `@_spi(PrimerInternal) public` (rule A2).
- Prefer the shortest, clearest code; omit unneeded keywords.
- **Localization**: add, change or fix strings with the `translate` skill (plugin `primer-core` from the
  primer-claude marketplace). The repo is the source of truth for translations.

## Rules

The rules are one line each, with an ID, in `.claude/rules/`. Claude Code loads `core.md` and `git.md`
in every session, and each other file when it reads a file that matches:

| Rule file | IDs | Loads for |
| --- | --- | --- |
| `.claude/rules/core.md` | C | every session |
| `.claude/rules/git.md` | G | every session |
| `.claude/rules/swift.md` | S | Swift under `Sources/`, `Modules/`, `Tests/`, `Debug App/` |
| `.claude/rules/architecture.md` | A | Swift under `Sources/` and `Modules/`, `Package*.swift`, podspecs |
| `.claude/rules/testing.md` | T | `Tests/`, `Modules/*/Tests/`, `Debug App/Tests/` |
| `.claude/rules/localization.md` | L | `.strings` files |
| `.claude/rules/checkout-components.md` | CC | CheckoutComponents sources, tests and demos |
| `.claude/rules/accessibility.md` | AX | CheckoutComponents sources |
| `.claude/rules/rule-authoring.md` | W | `.claude/`, `Docs/Conventions/`, `CLAUDE.md` |

A rule file loads when you read a matching file, not when you read a diff. When you review a change,
open the changed files first. A rule file can end with a Preferences section: conventions from code
review that need judgment. Follow them when you write or change code. Reasons and examples are in
`Docs/Conventions/`.

## CheckoutComponents

This branch carries CheckoutComponents, a SwiftUI checkout framework inside the SDK (iOS 15+).
`Sources/PrimerSDK/Classes/CheckoutComponents/CLAUDE.md` is the map of its code. `README.md` and
`API_REFERENCE.md` in the same folder hold the depth.

- **Entry points**: `PrimerCheckout` (managed SwiftUI flow), `PrimerCheckoutSession` +
  `.primerCheckoutSession(_:theme:onCompletion:)` (inline), `PrimerCheckoutPresenter` (UIKit).
- **Composable views**: `PrimerCardForm`, `PrimerPaymentMethods`, `PrimerVaultedPaymentMethods`. Each
  takes slot closures and resolves its session from the environment.
- Scope protocols are internal (rule CC8).
- Strings: `Modules/PrimerResources/Sources/PrimerResources/Resources/CheckoutComponentsLocalizable/{LANG}.lproj/CheckoutComponentsStrings.strings`

## Where to find more

`README.md`, `Contributing.md`, the PR template in `.github/`, the `Makefile` and `Docs/Conventions/`.

---

When compacting a conversation, always preserve the list of modified files, test commands, and current task context.
