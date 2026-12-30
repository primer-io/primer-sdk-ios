---
paths:
  - "Sources/**/*.swift"
  - "Modules/**/*.swift"
  - "Package*.swift"
  - "*.podspec"
---

# Architecture rules

These rules apply to SDK Swift code under `Sources/` and `Modules/`, to the `Package*.swift` manifests and to the podspecs.

- **A1** Write new asynchronous APIs as `async throws` functions, and do not add `Result` return types or `Result` completion handlers. Existing legacy networking, 3DS and NolPay code may keep them.
- **A2** Mark declarations that other SDK modules need but merchants must not use as `@_spi(PrimerInternal) public`, with no other SPI group name, and import them with `@_spi(PrimerInternal) import`.
- **A3** In SDK Swift code, import a module under `Modules/` only when `Package.swift` lists it as a dependency of the importing target, directly or through one of those dependencies. Modules under `Modules/` never import `PrimerSDK`.
- **A4** In SDK Swift files, put `@_spi(PrimerInternal) import` lines for modules under `Modules/` at file top level, never inside `#if canImport(...)` for that module. Only files gated on an optional vendor SDK nest their imports.
- **A5** Keep every `*.podspec` in the repo root at the same `s.version` and pin each dependency on another pod from this repo with `= #{s.version}`.
- **A6** Load SDK resources such as strings, images, fonts and nibs through `Bundle.primerResources`, and add a glob to `PrimerResources.podspec` for a new kind of resource. Only that accessor reads `Bundle.module`, and `Bundle.main` is only for host-app metadata such as the bundle identifier.
- **A7** In SDK Swift code, silence main-actor conformance warnings with `@preconcurrency` on the conformance instead of adding `@MainActor` to the protocol when the protocol is a public `@objc` delegate or has test mocks.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Use the three error types that conform to `PrimerErrorProtocol`: `PrimerError` for merchant-facing errors, `PrimerValidationError` for field validation, and `InternalError` for network and decoding errors.
- Never expose an `InternalError` to merchants directly.
- Pass an error through `handled(error:)` or `handled(primerError:)` before you rethrow it, so `ErrorHandler` logs it.
- Normalize an error with `error.normalizedForSDK` before it reaches merchants. `PrimerDelegateProxy` calls `error.exposedError` before it dispatches to merchant callbacks.
- Declare Drop-in delegates as `@objc public protocol`, for Objective-C interop.
