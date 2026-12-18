#!/usr/bin/env python3
# check_ai_files.py 0.1.0
"""Check that the AI instruction files of a repo are true and well formed.

Files in scope: every CLAUDE.md, .claude/rules/*.md, the pages under --pages-dir,
.claude/skills/**/SKILL.md and .claude/agents/*.md.

Checks:
  paths     A repo path in inline code must exist. A path is a token whose first
            segment is a top-level entry of the repo, or a bare file name with a known
            extension. Tokens with placeholders (<x>, {x}, $x) and fenced code blocks
            are not read. A path with * must match a file. An existing file followed
            by arguments, as in a command, passes.
  imports   An @file import in a CLAUDE.md must exist.
  globs     Every glob under paths: in a rule file must match a file.
  ids       Every list item in a rule file is "- **ID** text". An ID is letters plus a
            number. A file uses one prefix, no other file uses it, no ID repeats.
            List items under a "## Preferences" heading are preferences: they have
            no ID.
  size      A rule line or a preference has at most --max-words words, a rule file at most
            --max-rule-bytes bytes, the root CLAUDE.md at most --max-claude-lines lines.
  links     A rule file holds no web link.
  pages     When --pages-dir exists: the rule file X.md has the page X.md there, with a
            heading "### ID: ..." for each of its IDs and for no other ID, except IDs in
            the "Retired IDs" table of the README.md in that folder.
  mentions  "rule A2" or "rules G1 to G3" in a CLAUDE.md, a page, a skill or an agent
            must name IDs that exist.
  shared    Every file named in --shared-list must exist, and the list must name a
            branch on a "branch:" line. With --base-ref and --default-branch, when the
            base is that branch: a listed file that the change touches must be
            identical to the copy on origin/<default-branch>. A file the default
            branch does not have yet is not checked. Change a shared file on the
            default branch first.

--self-test builds small broken repos in a temp folder and fails unless each break is
reported. It proves that the checks can fail.

Exit codes: 0 clean, 1 problems found, 2 usage error.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile

EXTENSIONS = {
    "md", "swift", "yml", "yaml", "toml", "json", "py", "sh", "rb", "txt", "h", "m",
    "podspec", "xctestplan", "xcworkspace", "xcodeproj", "strings", "plist", "lock",
    "properties", "kt", "kts", "gradle", "xml", "ts", "tsx", "js", "go", "mod",
}
NOT_A_PATH = set("<>{}$()=|\"'\\,;")
RULE_LINE = re.compile(r"^- \*\*([A-Z]+[0-9]+)\*\* (.+)$")
ID_PARTS = re.compile(r"^([A-Z]+)([0-9]+)$")
INLINE_CODE = re.compile(r"`([^`\n]+)`")
IMPORT = re.compile(r"(?<![\w`/])@([A-Za-z0-9_./-]+\.[A-Za-z0-9]+)")
PAGE_HEADING = re.compile(r"^### ([A-Z]+[0-9]+):")
RULE_MENTION = re.compile(r"\brules? ([A-Z]{1,4}[0-9]+)(?: to ([A-Z]{1,4}[0-9]+))?\b")
LINK = re.compile(r"https?://")


def git(repo, *args, check=True):
    out = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if check and out.returncode != 0:
        raise RuntimeError("git %s: %s" % (" ".join(args), out.stderr.strip()))
    return out.stdout


class Repo:
    def __init__(self, root):
        self.root = root
        listed = git(root, "ls-files", "-z", "-c", "-o", "--exclude-standard").split("\0")
        self.files = {f for f in listed if f and os.path.exists(os.path.join(root, f))}
        self.dirs = set()
        for f in self.files:
            parts = f.split("/")
            for i in range(1, len(parts)):
                self.dirs.add("/".join(parts[:i]))
        self.top = {f.split("/")[0] for f in self.files}
        self.names = {os.path.basename(f) for f in self.files}

    def exists(self, path):
        path = os.path.normpath(path)
        return path in self.files or path in self.dirs

    def glob(self, pattern):
        out = git(self.root, "ls-files", "-z", "-c", "-o", "--exclude-standard", "--", ":(glob)" + pattern)
        return [f for f in out.split("\0") if f]

    def read(self, path):
        with open(os.path.join(self.root, path), encoding="utf-8") as handle:
            return handle.read()


def body_lines(text):
    """Yield (line number, line) outside frontmatter and fenced code blocks."""
    lines = text.split("\n")
    start = 0
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                start = i + 1
                break
    fenced = False
    for number, line in enumerate(lines[start:], start + 1):
        if line.lstrip().startswith("```"):
            fenced = not fenced
            continue
        if not fenced:
            yield number, line


def frontmatter_globs(text):
    lines = text.split("\n")
    if not lines or lines[0].strip() != "---":
        return []
    globs, in_paths = [], False
    for number, line in enumerate(lines[1:], 2):
        if line.strip() == "---":
            break
        if re.match(r"^paths:\s*$", line):
            in_paths = True
        elif in_paths and re.match(r"^\s+-\s+", line):
            globs.append((number, re.sub(r"^\s+-\s+", "", line).strip().strip("\"'")))
        elif not line.startswith(" "):
            in_paths = False
    return globs


def file_with_arguments(repo, token):
    """True for a command such as `Scripts/x.py --flag`: an existing file, then arguments."""
    words = token.split(" ")
    return any(os.path.normpath(" ".join(words[:i])) in repo.files for i in range(1, len(words)))


def path_problem(repo, token, holder):
    """Return a message when the token claims a repo path that does not exist."""
    if NOT_A_PATH & set(token) or token.startswith("-") or token.startswith("@"):
        return None
    first = token.split("/")[0]
    extension = token.rstrip("/").rsplit(".", 1)[-1].lower() if "." in os.path.basename(token.rstrip("/")) else ""
    if " " in token and first not in repo.top:
        return None
    here = os.path.dirname(holder)
    if any(c in token for c in "*?["):
        is_path = ("/" in token and first in repo.top) or token.startswith("*/") or token.startswith("**/") or extension in EXTENSIONS
        if not is_path:
            return None
        pattern = token + "**" if token.endswith("/") else token
        return None if repo.glob(pattern) else "no file matches `%s`" % token
    if "/" in token:
        if first in repo.top:
            return None if repo.exists(token) or file_with_arguments(repo, token) else "path `%s` does not exist" % token
        if repo.exists(os.path.join(here, token)):
            return None
        return "path `%s` does not exist" % token if extension in EXTENSIONS else None
    if extension not in EXTENSIONS or re.match(r"^\.[A-Za-z0-9]+$", token) and not repo.exists(token):
        return None
    if repo.exists(os.path.join(here, token)) or repo.exists(token) or token in repo.names:
        return None
    return "file `%s` does not exist" % token


def check(root, pages_dir="Docs/Conventions", max_words=45, max_rule_bytes=6000, max_claude_lines=200,
          base_ref=None, default_branch=None, shared_list=".claude/shared-files.txt"):
    repo = Repo(root)
    problems = []

    def add(path, line, message):
        problems.append((path, line, message))

    rule_files = sorted(f for f in repo.files if f.startswith(".claude/rules/") and f.endswith(".md"))
    claude_files = sorted(f for f in repo.files if os.path.basename(f) == "CLAUDE.md")
    pages = sorted(f for f in repo.files if f.startswith(pages_dir + "/") and f.endswith(".md"))
    others = sorted(f for f in repo.files if (f.startswith(".claude/skills/") and f.endswith("SKILL.md"))
                    or (f.startswith(".claude/agents/") and f.endswith(".md")))

    for path in rule_files + claude_files + pages + others:
        text = repo.read(path)
        for number, line in body_lines(text):
            for token in INLINE_CODE.findall(line):
                message = path_problem(repo, token.strip(), path)
                if message:
                    add(path, number, message)
            if path in claude_files:
                for target in IMPORT.findall(INLINE_CODE.sub("", line)):
                    if not repo.exists(target) and not repo.exists(os.path.join(os.path.dirname(path), target)):
                        add(path, number, "import @%s does not exist" % target)

    ids, prefixes = {}, {}
    for path in rule_files:
        text = repo.read(path)
        if len(text.encode("utf-8")) > max_rule_bytes:
            add(path, 1, "rule file has %d bytes, the limit is %d" % (len(text.encode("utf-8")), max_rule_bytes))
        for number, pattern in frontmatter_globs(text):
            if not repo.glob(pattern):
                add(path, number, "glob `%s` matches no file" % pattern)
        preferences = False
        for number, line in body_lines(text):
            if LINK.search(line):
                add(path, number, "a rule file holds no web link")
            if line.startswith("#"):
                preferences = line.strip().lower() == "## preferences"
            if not re.match(r"^\s*[-*] ", line):
                continue
            match = RULE_LINE.match(line)
            if preferences:
                words = len(line.split()) - 1
                if match:
                    add(path, number, "a preference has no ID, move %s above the Preferences heading" % match.group(1))
                elif words > max_words:
                    add(path, number, "preference has %d words, the limit is %d" % (words, max_words))
                continue
            if not match:
                add(path, number, "list item without an ID, write it as \"- **ID** text\"")
                continue
            rule_id, rule_text = match.group(1), match.group(2)
            prefix = ID_PARTS.match(rule_id).group(1)
            if rule_id in ids:
                add(path, number, "ID %s repeats, first use is %s:%d" % (rule_id, ids[rule_id][0], ids[rule_id][1]))
            else:
                ids[rule_id] = (path, number)
            owner = prefixes.setdefault(prefix, path)
            if owner != path:
                add(path, number, "prefix %s belongs to %s" % (prefix, owner))
            file_prefixes = {ID_PARTS.match(i).group(1) for i, where in ids.items() if where[0] == path}
            if len(file_prefixes) > 1:
                add(path, number, "a rule file uses one prefix, this file has %s" % ", ".join(sorted(file_prefixes)))
            words = len(rule_text.split())
            if words > max_words:
                add(path, number, "%s has %d words, the limit is %d" % (rule_id, words, max_words))

    for path in claude_files + pages + others:
        text = repo.read(path)
        if path == "CLAUDE.md" and text.count("\n") > max_claude_lines:
            add(path, 1, "root CLAUDE.md has %d lines, the limit is %d" % (text.count("\n"), max_claude_lines))
        for number, line in body_lines(text):
            for mention in RULE_MENTION.findall(line):
                for rule_id in filter(None, mention):
                    if rule_id not in ids:
                        add(path, number, "rule %s does not exist" % rule_id)

    if any(f.startswith(pages_dir + "/") for f in repo.files):
        retired = set()
        readme = pages_dir + "/README.md"
        if readme in repo.files:
            in_table = False
            for line in repo.read(readme).split("\n"):
                if line.startswith("## "):
                    in_table = line.strip().lower() == "## retired ids"
                elif in_table and line.startswith("|"):
                    cell = line.strip("|").split("|")[0].strip().strip("`")
                    if ID_PARTS.match(cell):
                        retired.add(cell)
        for rule_id in sorted(retired & set(ids)):
            add(readme, 1, "ID %s is retired and also in use at %s:%d" % (rule_id, ids[rule_id][0], ids[rule_id][1]))
        for path in rule_files:
            page = pages_dir + "/" + os.path.basename(path)
            mine = {i for i, where in ids.items() if where[0] == path}
            if not mine:
                continue
            if page not in repo.files:
                add(path, 1, "page %s is missing" % page)
                continue
            seen = {}
            for number, line in enumerate(repo.read(page).split("\n"), 1):
                match = PAGE_HEADING.match(line)
                if match:
                    seen[match.group(1)] = number
            for rule_id in sorted(mine - set(seen)):
                add(page, 1, "no heading \"### %s:\" for the rule at %s:%d" % (rule_id, ids[rule_id][0], ids[rule_id][1]))
            for rule_id in sorted(set(seen) - mine - retired):
                add(page, seen[rule_id], "heading for %s, which is not a rule of %s" % (rule_id, path))

    if shared_list in repo.files:
        shared, branches, changed = [], set(), set()
        for number, line in enumerate(repo.read(shared_list).split("\n"), 1):
            entry = line.split("#", 1)[0].strip()
            if entry.startswith("branch:"):
                branches.add(entry[len("branch:"):].strip())
            elif entry:
                shared.append(entry)
                if not repo.exists(entry):
                    add(shared_list, number, "shared file `%s` does not exist" % entry)
        if shared and not any(branches):
            add(shared_list, 1, "no \"branch:\" line names the branch that shares these files")
        if base_ref and default_branch and base_ref != default_branch and base_ref in branches:
            base = git(root, "merge-base", "origin/" + base_ref, "HEAD").strip()
            changed = set(git(root, "diff", "--name-only", base, "HEAD").split("\n"))
        for entry in shared:
            if entry not in changed:
                continue
            on_default = git(root, "rev-parse", "-q", "--verify", "origin/%s:%s" % (default_branch, entry), check=False).strip()
            if not on_default:
                continue
            on_head = git(root, "rev-parse", "-q", "--verify", "HEAD:" + entry, check=False).strip()
            if on_head != on_default:
                add(entry, 1, "shared file differs from origin/%s. Change it there first, then merge %s into %s"
                    % (default_branch, default_branch, base_ref))

    return sorted(set(problems))


def self_test():
    def make(root, files):
        subprocess.run(["git", "init", "-q", root], check=True)
        for name, text in files.items():
            full = os.path.join(root, name)
            os.makedirs(os.path.dirname(full) or root, exist_ok=True)
            with open(full, "w", encoding="utf-8") as handle:
                handle.write(text)

    def commit(root, message):
        git(root, "add", "-A")
        git(root, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", message)

    good = {
        "CLAUDE.md": "See @Makefile.md and `Sources/a.swift`. Run `Sources/a.swift --check`. Follow rule S1.\n",
        "Makefile.md": "x\n",
        "Sources/a.swift": "x\n",
        ".claude/rules/swift.md": "---\npaths:\n  - \"Sources/**/*.swift\"\n---\n\n# Swift\n\n- **S1** Keep `Sources/a.swift` short.\n"
                                  "\n## Preferences\n\n- Prefer short names.\n",
        "Docs/Conventions/README.md": "# Conventions\n\n## Retired IDs\n\n| ID | Rule |\n| --- | --- |\n| S9 | old |\n",
        "Docs/Conventions/swift.md": "# Swift\n\n### S1: Short files\nWhy: easier to read.\n\n### S9: Old\nWhy: retired.\n",
    }
    cases = [
        ("dead path", {"CLAUDE.md": "See `Sources/missing.swift`.\n"}, "does not exist"),
        ("dead path with a space", {"CLAUDE.md": "See `Sources/no dir/a.swift`.\n"}, "does not exist"),
        ("dead command path", {"CLAUDE.md": "Run `Sources/missing.swift --check`.\n"}, "does not exist"),
        ("dead import", {"CLAUDE.md": "See @Missing.md for more.\n"}, "import @Missing.md"),
        ("dead glob", {".claude/rules/swift.md": "---\npaths:\n  - \"Nope/**\"\n---\n- **S1** Keep `Sources/a.swift` short.\n"}, "matches no file"),
        ("repeated ID", {".claude/rules/swift.md": "- **S1** One.\n- **S1** Two.\n"}, "repeats"),
        ("no ID", {".claude/rules/swift.md": "- **S1** One.\n- Two without an ID.\n"}, "without an ID"),
        ("two prefixes", {".claude/rules/swift.md": "- **S1** One.\n- **T1** Two.\n"}, "one prefix"),
        ("long line", {".claude/rules/swift.md": "- **S1** " + "word " * 46 + "\n"}, "words"),
        ("web link", {".claude/rules/swift.md": "- **S1** See https://example.com for more.\n"}, "web link"),
        ("long preference", {".claude/rules/swift.md": "- **S1** One.\n\n## Preferences\n\n- " + "word " * 46 + "\n"}, "preference has"),
        ("ID under Preferences", {".claude/rules/swift.md": "- **S1** One.\n\n## Preferences\n\n- **S2** Two.\n"}, "a preference has no ID"),
        ("missing heading", {"Docs/Conventions/swift.md": "# Swift\n"}, "no heading"),
        ("unknown heading", {"Docs/Conventions/swift.md": "### S1: a\n\n### S2: b\n"}, "not a rule"),
        ("unknown mention", {"CLAUDE.md": "Follow rule S7.\n"}, "rule S7 does not exist"),
        ("unknown mention in a skill", {".claude/skills/x/SKILL.md": "Follow rules S1 to S8.\n"}, "rule S8 does not exist"),
        ("shared list without a branch", {".claude/shared-files.txt": ".claude/rules/swift.md\n"}, "no \"branch:\" line"),
        ("dead shared file", {".claude/shared-files.txt": "branch: feature\nSources/missing.swift\n"}, "shared file `Sources/missing.swift`"),
    ]
    failures = []
    with tempfile.TemporaryDirectory() as temp:
        root = os.path.join(temp, "good")
        make(root, good)
        found = check(root)
        if found:
            failures.append("clean repo reported problems: %s" % found)
        for index, (name, changes, expected) in enumerate(cases):
            root = os.path.join(temp, "case%d" % index)
            files = dict(good)
            files.update(changes)
            make(root, files)
            found = check(root)
            if not any(expected in message for _, _, message in found):
                failures.append("%s: not reported" % name)
        root = os.path.join(temp, "shared")
        files = dict(good)
        files[".claude/shared-files.txt"] = "branch: feature\n.claude/rules/swift.md\n"
        make(root, files)
        commit(root, "base")
        base = git(root, "rev-parse", "HEAD").strip()
        for branch in ("main", "feature", "stacked"):
            git(root, "update-ref", "refs/remotes/origin/" + branch, base)
        with open(os.path.join(root, ".claude/rules/swift.md"), "a", encoding="utf-8") as handle:
            handle.write("- Prefer tidy files.\n")
        commit(root, "edit a shared file on the feature branch")
        found = check(root, base_ref="feature", default_branch="main")
        if not any("shared file differs" in message for _, _, message in found):
            failures.append("shared file edit: not reported")
        if check(root, base_ref="main", default_branch="main"):
            failures.append("shared guard ran for the default branch")
        if check(root, base_ref="stacked", default_branch="main"):
            failures.append("shared guard ran for a branch the list does not name")
    for failure in failures:
        print("self-test: " + failure)
    print("self-test: %d cases, %d failed" % (len(cases) + 4, len(failures)))
    return 1 if failures else 0


def main():
    parser = argparse.ArgumentParser(description="Check the AI instruction files of a repo.")
    parser.add_argument("--repo", default=".")
    parser.add_argument("--pages-dir", default="Docs/Conventions")
    parser.add_argument("--max-words", type=int, default=45)
    parser.add_argument("--max-rule-bytes", type=int, default=6000)
    parser.add_argument("--max-claude-lines", type=int, default=200)
    parser.add_argument("--base-ref", help="target branch of the pull request")
    parser.add_argument("--default-branch", help="default branch of the repo")
    parser.add_argument("--shared-list", default=".claude/shared-files.txt")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if bool(args.base_ref) != bool(args.default_branch):
        parser.error("--base-ref and --default-branch go together")
    try:
        problems = check(args.repo, args.pages_dir.rstrip("/"), args.max_words, args.max_rule_bytes,
                         args.max_claude_lines, args.base_ref, args.default_branch, args.shared_list)
    except RuntimeError as error:
        print("error: %s" % error, file=sys.stderr)
        return 2
    annotate = os.environ.get("GITHUB_ACTIONS") == "true"
    for path, line, message in problems:
        print("%s:%d: %s" % (path, line, message))
        if annotate:
            print("::error file=%s,line=%d::%s" % (path, line, message))
    print("%d problem%s" % (len(problems), "" if len(problems) == 1 else "s"))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
