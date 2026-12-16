---
paths:
  - ".claude/**"
  - "Docs/Conventions/**"
  - "**/CLAUDE.md"
---

# Rule authoring

These rules apply when a change adds or edits a rule file under `.claude/rules/`, a page under `Docs/Conventions/` or a `CLAUDE.md`.

- **W1** Write each rule line in a `.claude/rules/` file as one imperative sentence that a reviewer can check in a diff, plus at most one more sentence for an exception or a short reason, 45 words at most in total.
- **W2** In a `.claude/rules/` line, put identifiers, paths and commands in backticks, name only things that exist in the repo, and leave out history, person names, ticket keys, links and names of private repositories. The opening sentence of the rule file says where its rules apply.
- **W3** Give each rule line in `.claude/rules/` an ID made of its file's prefix and a number, never reuse an ID, and list the ID of each removed rule in the Retired IDs table of `Docs/Conventions/README.md`.
- **W4** Put the reason and examples for a `.claude/rules/` line on its page under `Docs/Conventions/`, not in the rule file, and give a convention that a tool already enforces no rule line but a row in the tooling table of `Docs/Conventions/README.md`.
- **W5** Put a convention that needs judgment, and that no automated gate depends on, under the `## Preferences` heading at the end of its `.claude/rules/` file, as a list item of at most 45 words without an ID.
