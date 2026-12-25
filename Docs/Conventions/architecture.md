# Architecture conventions

The rules in `.claude/rules/architecture.md` apply to SDK Swift code under `Sources/` and `Modules/`, to the `Package*.swift` manifests and to the podspecs.

## Rules

### A1: Async throws for new asynchronous APIs

Why: One error and concurrency model keeps call sites to a single `try await` and lets errors travel as thrown errors instead of values that each caller must unwrap. New code can call legacy code that still takes a `Result` completion through `awaitResult` in `PrimerFoundation`, so it does not need to add `Result` to work with it.

```swift
// Follow
func fetchConfiguration() async throws -> PrimerAPIConfiguration
// Avoid
func fetchConfiguration(completion: @escaping (Result<PrimerAPIConfiguration, Error>) -> Void)
```

### A2: One SPI group for cross-module API

Why: An `@_spi(PrimerInternal) public` declaration is visible only to files that import the module with `@_spi(PrimerInternal) import`, so other SDK modules can use it while a merchant's plain `import PrimerSDK` cannot. Plain `public` would add the declaration to the merchant API. A second group name would need its own import line in every file that uses it.

```swift
// Follow
@_spi(PrimerInternal) import PrimerFoundation
// Avoid
@_spi(Internal) import PrimerFoundation
```

### A3: Import only declared module dependencies

Why: `Package.swift` then stays a true description of the module graph. `PrimerSDK` lists every module under `Modules/` as a dependency, so a module that imported `PrimerSDK` would create a dependency cycle.

### A4: No canImport gate on SDK modules

Why: When `canImport` is false, the compiler drops the code inside the gate without an error, so a broken dependency setup shows up as missing behavior instead of a build failure. Optional vendor SDKs are the exception because they are absent in some builds.

```swift
// Follow
@_spi(PrimerInternal) import PrimerFoundation
// Avoid
#if canImport(PrimerFoundation)
@_spi(PrimerInternal) import PrimerFoundation
#endif
```

### A5: Podspecs share one version

Why: Commitizen bumps `s.version` in every `*.podspec` at release, as `version_files` in `.cz.toml` lists, and all pods ship from the same tag. The `= #{s.version}` pin makes CocoaPods resolve each module at the same version as the pod that depends on it, so modules from different releases are never mixed. `Primer3DS` comes from another repository and is not pinned this way.

### A6: Load resources through Bundle.primerResources

Why: `Bundle.primerResources` returns the `PrimerResources.bundle` resource bundle in CocoaPods builds and `Bundle.module` in Swift Package Manager builds, so one call works in both. `Bundle.module` exists only in Swift Package Manager builds, and `Bundle.main` is the host app's bundle, not the SDK's resource bundle. CocoaPods copies only files that match a glob in `PrimerResources.podspec`, so a new kind of resource without a glob is missing from CocoaPods builds.

```swift
// Follow
NSLocalizedString(key, bundle: .primerResources, comment: "")
// Avoid
NSLocalizedString(key, bundle: .main, comment: "")
```

### A7: Prefer @preconcurrency over isolating the protocol

Why: Adding `@MainActor` to a public `@objc` delegate protocol changes merchant API, because every merchant type that conforms becomes subject to main-actor isolation. On a protocol with test mocks it forces every mock to be main-actor isolated too. `@preconcurrency` on the conformance silences the warning and changes only the conforming type.
