# Git rules

These rules apply to every commit and pull request in this repository.

- **G1** Start every commit subject and the pull request title with a Conventional Commits type and a colon, such as `fix:`, `feat:`, `chore:`, `refactor:`, `ci:`, `docs:`, `test:` or `perf:`. Danger fails a pull request title without one.
- **G2** Write the pull request description from `.github/pull_request_template.md`: the Jira ticket, what the change does, each breaking change with its reason, manual testing steps, and screenshots for UI changes. Remove the Manual Testing and Screenshots sections only when they do not apply.
- **G3** Leave `Co-Authored-By` and `Signed-off-by` trailers out of commit messages and pull request bodies.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Write the pull request title for merchants. It becomes the subject of the squash commit and a line of `CHANGELOG.md`.
- Keep the pull request title at 72 characters or fewer.
- Treat an added or changed `public` signature as a possible breaking change for merchants, and say so in the breaking changes line of the description.
