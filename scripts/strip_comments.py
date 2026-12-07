#!/usr/bin/env python3
"""Take the comments out of the lab's code, and put them in a Markdown file.

**The rule**: the code says what it does; the Markdown beside it says why.
So every `lab/NN-*.luau` gets a `lab/NN-*.md` with the explanation, and the
code keeps nothing but code.

The same for the Python originals in `lab/python/`.

    python3 scripts/strip_comments.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LAB = ROOT / "lab"


def lua_comments(text: str) -> tuple[str, str]:
    """The header block, and the code without any comment."""
    header = ""
    match = re.search(r"^--\[\[(.*?)^\]\]\n", text, re.MULTILINE | re.DOTALL)
    if match:
        header = match.group(1)
        text = text[: match.start()] + text[match.end() :]

    lines = []
    for line in text.split("\n"):
        stripped = line.strip()
        if stripped.startswith("--"):
            continue
        lines.append(cut_lua_comment(line))
    return header, "\n".join(lines)


def cut_lua_comment(line: str) -> str:
    """Cut a trailing `-- comment`, but not one inside a string."""
    in_string = False
    quote = ""
    index = 0
    while index < len(line):
        character = line[index]
        if in_string:
            if character == "\\":
                index += 2
                continue
            if character == quote:
                in_string = False
        elif character in "\"'":
            in_string = True
            quote = character
        elif character == "-" and line[index : index + 2] == "--":
            # A `--` that is not inside a string starts a comment.
            return line[:index].rstrip()
        index += 1
    return line.rstrip()


def python_comments(text: str) -> str:
    """The Python code without its comments and docstrings."""
    lines = []
    in_docstring = False
    for line in text.split("\n"):
        stripped = line.strip()
        if in_docstring:
            if stripped.endswith('"""') or stripped.endswith("'''"):
                in_docstring = False
            continue
        if stripped.startswith('"""') or stripped.startswith("'''"):
            # A docstring that opens and closes on the same line goes away
            # entirely; one that opens alone stays open until its end.
            if len(stripped) < 6 or not (
                stripped.endswith('"""') and stripped != '"""'
            ):
                in_docstring = True
            continue
        if stripped.startswith("#"):
            continue
        lines.append(line.rstrip())
    return "\n".join(lines)


def main() -> int:
    for path in sorted(LAB.glob("*.luau")):
        text = path.read_text()
        header, code = lua_comments(text)
        name = path.with_suffix(".md")
        if header.strip() and not name.exists():
            name.write_text(header.strip() + "\n")
        path.write_text(code.lstrip("\n"))
        print(f"  {path.name} → {name.name}")

    for path in sorted((LAB / "python").glob("*.py")):
        text = path.read_text()
        path.write_text(python_comments(text).lstrip("\n"))
        print(f"  {path.name} → （说明在 lab/ 的 .md 里）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
