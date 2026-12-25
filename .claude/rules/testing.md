---
paths:
  - "Tests/**"
  - "Modules/*/Tests/**"
  - "Debug App/Tests/**"
---

# Testing rules

These rules apply to test code that a change adds or edits under `Tests/`, `Modules/*/Tests/` and `Debug App/Tests/`.

- **T1** Every test method must assert its outcome, directly or through a shared assertion helper. A test that only calls code without checking the result, asserts `XCTAssertTrue(true)`, re-asserts a value it just set or tests a mock itself is not accepted.
- **T2** Name each test file `{Subject}Tests.swift` after the type it tests, and name a standalone mock file `Mock{Name}.swift` after the type it replaces, without a `Protocol` suffix.
- **T3** Declare every `XCTestCase` subclass as `final class`. Test classes are not designed for inheritance.
- **T4** Write test doubles by hand and, where the production type is a protocol, conform to it. Do not add a mocking framework to `Package.swift`, the podspecs or `Debug App/Podfile`.
- **T5** Declare stored call counters on mocks as `private(set) var ...CallCount` and increment them inside the mock, so tests can read them but cannot overwrite them.
- **T6** When a test class stores a `sut` property, create it and its mocks in `setUp()` and set `sut` to `nil` in `tearDown()`.
- **T7** Name test methods in snake_case as `test_{context}_{condition}_{result}`. The parts after `test_` name the subject, the condition and the expected outcome.
- **T8** Do not add a test that only renders a SwiftUI view body or only checks that it does not crash to raise coverage; list view-only source files in `sonar.coverage.exclusions` and test the logic behind the view.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Name the system under test `sut`, and set the mocks to `nil` in `tearDown()` together with it.
- Structure a test body with `// Given`, `// When` and `// Then` comments.
- Prefer `async throws` test methods.
- Give a mock configurable return values and error injection, and capture the parameters of each call so a test can verify them.
- Give a mock a `reset()` method and static factory methods for common states.
- Use the shared helpers before you write your own: `SDKSessionHelper` sets up global SDK state for a test, and `JWTFactory` builds valid JWT tokens.
- Declare a test class's stored `sut` and mock properties `private`.
- Put `@MainActor` on the test class when it is needed, not on individual test methods.
- Use `CaseIterable` and `allCases` when a test covers every case of an enum.
- Use helpers to reduce boilerplate across similar tests.
- In async tests, wait for an expectation or for the awaited value instead of a fixed `Task.sleep`.
