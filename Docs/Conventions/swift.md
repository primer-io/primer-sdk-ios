# Swift conventions

The rules are in `.claude/rules/swift.md`. They apply to Swift code that a change adds or edits under `Sources/`, `Modules/`, `Tests/` and `Debug App/`.

## Rules

### S1: Keep the name when unwrapping

Why: A second name for the same value makes the reader track two names for one thing. Swift supports `if let value` and `guard let self`, so a new name such as `strongSelf` adds nothing.

### S2: Pass references, not forwarding closures

Why: A closure that only calls one function adds a level of nesting and hides which function runs. A method reference holds `self` strongly, so it is unsafe where a cycle can form: when an object that `self` owns stores the closure, for example in a callback property, the closure captures `[weak self]`.

### S3: No Foundation or UIKit next to SwiftUI

Why: On iOS, `import SwiftUI` already makes `UIKit` and `Foundation` available. The extra import changes nothing and only adds a line to keep in sync.

### S4: Extract view pieces as make methods

Why: One shape for extracted view pieces makes them easy to find, and a method can take parameters when a piece later needs input. `@ViewBuilder` is needed only to return different view types from `if` or `switch` branches, so on a single expression it adds noise.

### S5: No getter methods for readable properties

Why: A method that only returns a property gives callers two ways to read one value and adds a call that does no work. A protocol can require such a method, which is why that case is allowed.

### S6: No debug prints or commented-out code

Why: The SDK ships to merchants as source through the podspecs and `Package.swift`, so a `print` in SDK code writes to the merchant app's console. SDK logs go through `PrimerLogging.shared.logger`, which is silent unless the merchant sets a logger. Commented-out code is never compiled, so it goes stale, and git history already keeps the old version.

### S7: Make new classes final

Why: `final` states that a class is not designed for subclassing, and it lets the compiler call its methods directly instead of through dynamic dispatch. A class that is meant to be subclassed should say so by leaving out `final`.

### S8: Caseless enums for static namespaces

Why: The compiler does not let anyone create a value of a caseless `enum`. A `private init() {}` still lets code inside the type create one, and it is one more line to read.

### S9: One top-level type per file

Why: When the file name matches the type, a reader finds the type from the file list, and a change to one type stays in one file in the diff.

### S10: Comments only for reasons, one line

Why: Code shows what it does, so a comment that restates it goes stale when the code changes and nobody updates the comment. The SDK ships as source, so merchants read these comments too.

### S11: No ticket keys in comments

Why: A merchant reading the SDK source cannot open the ticket. The pull request template has a place for the ticket, and git history links each line to its pull request.
