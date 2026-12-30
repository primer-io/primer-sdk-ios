# Localization conventions

The rules in `.claude/rules/localization.md` apply to every `.strings` file that a change adds to or edits.

## Rules

### L1: Translate new strings in the same pull request

Why: The translation check in CI, `Scripts/check_translations.py` run by `.github/workflows/check-translations.yml` on every pull request, fails a key that the pull request adds or changes when it is missing or empty in a locale file or whose placeholders differ from English. It accepts a value copied from English, and it checks only the keys a pull request touches, so a copied value is not checked again until that key changes. Users of that language then see English text in a translated screen.
