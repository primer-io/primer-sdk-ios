---
paths:
  - "**/*.strings"
---

# Localization rules

This rule applies to every `.strings` file that a change adds to or edits.

- **L1** Translate each string a pull request adds or changes into every language of its catalog in that same pull request, and do not copy the English text into locale files. Keep English only for brand names.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Run the translation check before you push, with the arguments CI uses: `python3 Scripts/check_translations.py --base "$(git merge-base origin/<target branch> HEAD)" --exclude 'Debug App/**'`.
