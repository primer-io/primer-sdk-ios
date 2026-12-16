# Git conventions

`.claude/rules/git.md` holds the rules for every commit and pull request in this repository.

## Rules

### G1: Conventional Commits type on subjects and titles

Why: The release workflow in `.github/workflows/create-release.yml` runs `cz bump --changelog`. Commitizen reads the commit types to pick the next version and to group the lines of `CHANGELOG.md`. Danger checks only that the pull request title starts with a type. It does not check the colon, so the reviewer does.

```shell
# Follow
fix: Retry client session polling after a timeout
# Avoid: Danger accepts both, because each starts with "fix"
fix retry polling
fixed polling after a timeout
```

### G2: Pull request description follows the template

Why: No tool reads the pull request description, so the template is the only structure a reviewer can rely on. Its Reviewer Checklist and Before Merging sections ask about the title prefix and breaking changes, and a reviewer can only check those when the description names them.

### G3: No co-author or sign-off trailers

Why: The person who opens the pull request answers for the change, so a trailer that credits a tool adds nothing to the history. No workflow or Danger check in this repository uses a sign-off, so a `Signed-off-by` line has no purpose here.
