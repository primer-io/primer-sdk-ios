---
paths:
  - "Sources/**/*.swift"
  - "Modules/**/*.swift"
  - "Tests/**/*.swift"
  - "Debug App/**/*.swift"
---

# Swift rules

These rules apply to Swift code that a change adds or edits under `Sources/`, `Modules/`, `Tests/` and `Debug App/`.

- **S1** Unwrap an optional under its own name (`if let value`, `guard let self`) instead of binding it to a new name such as `strongSelf`. A new name is fine when the right side is not a plain identifier, such as a cast or a call.
- **S2** Pass a function or initializer reference instead of a closure that only forwards to it, for example `.map(String.init)` or `Button(action: onRetry)`. Where another object stores the closure, use a `[weak self]` closure instead, to avoid a retain cycle.
- **S3** Do not import `Foundation` or `UIKit` in a Swift file that already imports `SwiftUI`.
- **S4** Extract a SwiftUI view piece as a `func make...() -> some View` method, and add `@ViewBuilder` only when its body branches with `if` or `switch` into different views.
- **S5** Do not add a method that only returns a stored property callers can already read; let callers access the property directly, unless a protocol requirement needs the method.
- **S6** Remove leftover debug `print` statements and commented-out code from Swift source files before opening the pull request.
- **S7** Declare every new class `final` unless it is designed for subclassing, such as a base class that other types inherit from.
- **S8** Declare a type that only holds static members and is never instantiated as a caseless `enum`, not as a `class` or `struct` with a `private init() {}`.
- **S9** Put each top-level type in its own Swift file. Nested types and small private helper types used only by that type may share its file.
- **S10** Write a Swift code comment only for a reason the code cannot show, and keep it to one line. Doc comments on public merchant-facing API may be longer.
- **S11** Never put ticket keys or audit references in Swift code comments. They go stale and leak internal process into the shipped SDK.

Also write these from the start: `if let value` shorthand, no `return` in a single-expression body, no `self.` where Swift does not need it, `let value = if ...` or `switch ...` expressions, `isEmpty` instead of comparing `count` with zero, no `internal` keyword. SwiftFormat checks the ones that `BuildTools/.swiftformat` lists.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Do not wrap a computed or nested property that callers can already read in a convenience method; let callers access it directly.
- Make an existing class `final` when you edit it and it is not designed for subclassing.
- In a `Task` closure, capture `[self]` instead of writing `self.` on every member, and use `[weak self]` only when there is a retain cycle risk.
- Use an implicit member expression when the type is inferrable: `.center`, `.degrees(180)` or `.primary`, not the full type name.
- Transform an optional with `optional.map`, for example `method.backgroundColor.map(Color.init)`, instead of unwrapping it and wrapping it again.
- Use nil coalescing for a default: `value ?? .fallback`, not an `if let` with an `else` branch.
- Prefer the standard library, such as `contains(where:)`, `map`, `compactMap` and `filter`, over a manual loop with a flag.
- Use `Group` only to apply a shared modifier.
- Order the members of a type: stored properties, computed properties, initializers, functions. Within each group order by access: public, default, `private(set)`, private. At the same access level, protocol conformance properties come first.
- Default to `private` for properties, methods and types, and widen access only when the compiler requires it.
- Do not add `private(set)` to a property of a type that is already `private`.
- Do not repeat `private` on the members of a `private` extension.
- Add `@discardableResult` to a function whose return value is often unused, such as registration, builder and chainable methods.
- Extract a multi-condition `if` expression into a named computed property.
- Do not write a doc comment that only restates the name of the function or type.
- Do not add `// MARK:` to a trivial section, such as two or three simple properties.
- Inline a variable that is used only once on the next line.
- Do not hardcode values: extract strings and numbers into constants.
- Use a ternary for a simple conditional assignment.
- Combine guards that share the same exit, as in `guard let a, let b else { return }`, and keep them separate when different conditions need different handling.
- Do not give a property a default value when the initializer already sets it.
- Prefer a non-optional parameter with a default over an optional one with a fallback inside the body: `type: String = "PAYMENT_CARD"`, not `type: String? = nil` with `??` in the body.
- Use a `typealias` for a complex or repeated type signature, and for a tuple with more than two elements.
- Use `let` for a property that is assigned only in `init`, and `var` only when it is reassigned later.
