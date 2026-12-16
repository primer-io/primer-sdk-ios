# Rule authoring conventions

`.claude/rules/rule-authoring.md` applies to the rule files under `.claude/rules/`, the pages under `Docs/Conventions/` and every `CLAUDE.md`.

## Rules

### W1: One checkable sentence per rule line

Why: A reviewer uses the rule line to decide whether a diff passes, so a rule that cannot be checked in a diff leads to argument instead of a decision. The word limit keeps each rule file short enough to read in full before every change that its `paths:` list covers.

### W2: Real names, a scope, nothing private

Why: Backticks make a name easy to search for, and a name that does not exist in the repo sends the reader to look for something that is not there. A rule without a scope gets applied to code it was not written for. The repository is public, so person names, ticket keys, internal links and private repository names must not appear in it.

### W3: Stable IDs with a retired list

Why: A review comment can cite a rule by its ID, for example `S7`, instead of quoting it. If an ID were given to a second rule, older comments and commits that cite it would point to the wrong rule. The Retired IDs table records each removed ID so that nobody uses it again.

### W4: Reasons on pages, tool rules in the table

Why: The rule file is read before every matching change, while the reason and examples are needed only when someone questions a rule, so they live on the page. A convention that a tool enforces already fails the check in that tool, for example SwiftFormat in `.github/workflows/code-quality.yml` with `BuildTools/.swiftformat`. A rule line for it would repeat the tool config and could drift away from it.

### W5: Preferences stay in the rule file, without an ID

Why: A convention from code review shapes the code an agent writes, so it has to load together with the rules for the same files. It needs judgment, so a check cannot decide it. It sits under its own heading and has no ID, so no automated gate treats it as a rule.
