# CLAUDE.md

Guidance for Claude Code (claude.ai/code) and other AI agents working in this repo.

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
- `Package*.swift` — SPM manifests at the repo root (vanilla + optional integrations: 3DS, Klarna, NolPay, Stripe).
  `Packages/` holds only a shared Xcode scheme, no manifest.
- Podspecs: `PrimerSDK.podspec` (umbrella) + one per module

**Release-managed — don't hand-edit:**
- `Sources/PrimerSDK/Classes/version.swift` — bumped by commitizen on release (`.cz.toml`), together with the podspecs.

## Setup & run

Open `PrimerSDK.xcworkspace`. On first clone and after switching branches, install pods — `Pods/` is gitignored, so the build fails without it:

```bash
bundle install
cd "Debug App" && bundle exec pod install && cd ..
```

Find an available simulator, then build the Debug App. CI pins `iPhone 17 Pro` on iOS 26.2 (`fastlane/Fastfile`); match it locally when you can:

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
it. Klarna, NolPay and Stripe on SPM are covered by the `Package.<Wrapper>.swift` CI builds; iPay88 has none yet.

## Tests

Unit tests run via the `PrimerSDKTests` scheme; test plans live in `Debug App/Tests/`
(`UnitTestsTestPlan.xctestplan`, `DebugAppTestPlan.xctestplan`). CI runs two schemes,
`PrimerSDKTests` and `DebugAppTests` (lane `test_sdk_and_debug_app` in `fastlane/Fastfile`).

```bash
# All unit tests
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "PrimerSDKTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  test

# Single test class
xcodebuild -workspace PrimerSDK.xcworkspace \
  -scheme "PrimerSDKTests" \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
  -testPlan "UnitTestsTestPlan" \
  -only-testing:"Tests/SomeClassTests" \
  test
```

## UI verification

For UI changes, build the Debug App, boot a simulator (`xcrun simctl boot`), install and launch
the app (bundle ID `com.primerapi.PrimerSDKExample`), navigate to the affected screen, and take
screenshots (`xcrun simctl io booted screenshot`) to verify visually.

## Acceptance gates (must pass before merge)

Danger runs on every PR (`Dangerfile.swift`) and is the main gate:

- **Conventional PR title** — Danger hard-fails titles that don't start with a conventional
  prefix (`fix`, `feat`, `chore`, `ci`, `refactor`, `docs`, `perf`, `test`, `build`, `revert`, `style`,
  `BREAKING CHANGE`). PRs from `release*` branches are exempt.
- **SwiftLint** — Danger lints changed Swift files outside `Tests/` and `Debug App/` inline against
  `Debug App/.swiftlint.yml`.
  Key limits: line 150, file 500/800, function body 60/100, cyclomatic 12/20.
- **SwiftFormat** — CI-enforced, config `BuildTools/.swiftformat` (`--swift-version 5.9`).
- **Unit tests** green.
- **SonarCloud** — coverage / quality gate enforced server-side (no threshold in the repo).
- **Translations** — `check-translations.yml` runs `Scripts/check_translations.py`: every key the
  PR adds or changes must be in every locale file of its catalog, non-empty, with the English
  placeholders, and in Latin script for Serbian. Old gaps on untouched keys are ignored.

Run quality checks on changed files before committing:

```bash
swiftformat <file.swift> --config BuildTools/.swiftformat
swiftlint lint --fix --config "Debug App/.swiftlint.yml"
swiftlint lint --config "Debug App/.swiftlint.yml"
python3 Scripts/check_translations.py --base "$(git merge-base origin/bn/feature/checkout-components HEAD)" \
  --exclude 'Debug App/**'
```

## Conventions & guardrails

- **Conventional Commits**: `fix:`, `feat:`, `chore:`, `refactor:`, `ci:`, `docs:`, `test:`, `perf:`.
  Sentence-case, imperative subjects (~50 chars), ~72 char body lines; prioritize clarity over
  strict limits: `fix: Add retry logic for polling`.
- **PRs** use `.github/pull_request_template.md` and require a Jira ticket (`CHKT-XXXX`).
- **Access control**: prefer `public` for public API; don't spell out the default `internal`.
  For internal API that must cross module boundaries, use `@_spi(PrimerInternal) public` and
  consume it with `@_spi(PrimerInternal) import PrimerFoundation` (etc.) — not plain `public`.
- Prefer the shortest, clearest code; omit unneeded keywords.
- **Localization**: add or change strings with the `translate` skill (plugin `primer-core` from the
  primer-claude marketplace). A new or changed string ships translated into every language of its
  catalog in the same PR. The repo is the source of truth for translations.

## CheckoutComponents

This branch carries CheckoutComponents: a slot-based SwiftUI payment checkout framework with
Android API parity, targeting **iOS 15+**. `Sources/PrimerSDK/Classes/CheckoutComponents/CLAUDE.md`
is the full guide.

- **Entry points**: `PrimerCheckout` (managed SwiftUI modal), `PrimerCheckoutSession` +
  `.primerCheckoutSession(_:theme:onCompletion:)` (composable/inline), `PrimerCheckoutPresenter` (UIKit).
- **Composable views**: `PrimerCardForm`, `PrimerPaymentMethods`, `PrimerVaultedPaymentMethods` —
  each exposes `@ViewBuilder` slots and resolves its session from the environment.
- **Observable sessions** (`PrimerCardFormSession`, `PrimerSelectionSession`) bridge internal
  scope `AsyncStream<State>` into `@Published` state; **`*Defaults`** namespaces provide default
  slot bodies and per-field building blocks for recomposition. Scope protocols are **internal**.
- **Internals**: custom actor-based DI container, Clean Architecture layers
  (Domain/Data/Presentation/Core/Navigation), state-driven navigation over `AsyncStream`,
  a rules-based validation system, and a `PrimerCheckoutTheme` design-token system (no per-field
  styling structs).

## Context rules

- Swift coding style: `.claude/rules/coding-style.md` (loaded for Swift files in `Sources/`, `Tests/` and `Debug App/`)
- Architecture, error handling, and public API patterns: `.claude/rules/architecture.md` (loaded when working in Sources)
- Testing patterns, mocks, and utilities: `.claude/rules/testing.md` (loaded when working in Tests)
- Accessibility and CheckoutComponents patterns: `.claude/rules/accessibility.md`, `.claude/rules/checkout-components.md` (loaded when working in CheckoutComponents)
- Localization rules: `.claude/rules/localization.md` (loaded when working with `*.strings` files)

## Localization

CheckoutComponents localization files: `Modules/PrimerResources/Sources/PrimerResources/Resources/CheckoutComponentsLocalizable/{LANG}.lproj/CheckoutComponentsStrings.strings` (57 languages)

## Where to find more

`README.md`, `Contributing.md`, the PR template in `.github/`, and the `Makefile`.

---

When compacting a conversation, always preserve the list of modified files, test commands, and current task context.
