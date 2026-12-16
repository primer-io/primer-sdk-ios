# Testing conventions

`.claude/rules/testing.md` holds the rules for test code under `Tests/`, `Modules/*/Tests/` and `Debug App/Tests/`.

## Rules

### T1: Every test asserts its outcome

Why: A test without an assertion passes as long as the code does not crash. It adds coverage but cannot catch a wrong result. A test that checks a mock or a value it just set tests the test code, not the SDK.

### T2: Test and mock files named after their subject

Why: A reader finds the tests for a type by looking for its `{Subject}Tests.swift` file, and a reviewer can see when a changed type has no test file. A mock named after the type it replaces, such as `MockTokenizationService` for `TokenizationServiceProtocol`, says what it stands in for and matches the existing mocks.

### T3: Test classes are final

Why: XCTest runs every test method that a class inherits from another `XCTestCase` subclass, so a subclass silently runs the base class's tests again. `final` rules this out and tells the reader the class is not a base class.

### T4: Hand-written test doubles, no mocking framework

Why: Hand-written doubles are plain Swift that a reviewer reads in the diff, with no extra dependency and no code generation step. A mocking framework would be one more package to declare in `Package.swift`, a podspec or `Debug App/Podfile` and to keep up to date.

### T5: Mock call counters are read-only to tests

Why: Tests compare a call counter with the expected number of calls. If a test can write the counter, it can reset or set it and hide a wrong number of calls.

### T6: Create the subject in setUp, release in tearDown

Why: XCTest creates one test class instance per test method and keeps the instances until the run ends, so a `sut` that is not set to `nil` stays in memory, with everything it holds, for the whole run. Creating it in `setUp()` gives each test a fresh instance with no state left from another test.

### T7: Snake case test method names

Why: The method name is what the test report shows. A name that states the subject, the condition and the expected result tells the reader what failed without opening the file.

### T8: No render-only SwiftUI tests for coverage

Why: SonarCloud reads `sonar.coverage.exclusions` in `sonar-project.properties` and leaves the listed files out of the coverage measure. A test that only renders a view raises the number without checking behavior, while the logic behind the view is where a wrong result can be caught.
