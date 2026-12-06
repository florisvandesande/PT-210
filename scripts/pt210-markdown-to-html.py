#!/usr/bin/env python3
"""Convert the Markdown subset used by PT-210 Services into safe local HTML."""

from __future__ import annotations

import html
import re
import sys


LIST_MARKER = re.compile(r"^( *)([-+*]|\d+[.)])[ \t]+(.*)$")
HEADING = re.compile(r"^ {0,3}(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$")
HORIZONTAL_RULE = re.compile(r"^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$")


def inline_html(value: str) -> str:
    escaped = html.escape(value, quote=True)
    code_segments: list[str] = []

    def keep_code(match: re.Match[str]) -> str:
        code_segments.append(f"<code>{match.group(1)}</code>")
        return f"\x00{len(code_segments) - 1}\x00"

    escaped = re.sub(r"`([^`]+)`", keep_code, escaped)
    escaped = re.sub(r"\*\*(.+?)\*\*|__(.+?)__", lambda m: f"<strong>{m.group(1) or m.group(2)}</strong>", escaped)
    escaped = re.sub(r"~~(.+?)~~", lambda m: f"<del>{m.group(1)}</del>", escaped)
    escaped = re.sub(r"(?<!\*)\*([^*]+)\*(?!\*)", r"<em>\1</em>", escaped)
    escaped = re.sub(r"\x00(\d+)\x00", lambda m: code_segments[int(m.group(1))], escaped)
    return escaped


def leading_spaces(line: str) -> int:
    prefix = line[: len(line) - len(line.lstrip(" \t"))]
    return sum(4 if char == "\t" else 1 for char in prefix)


def list_marker(line: str) -> re.Match[str] | None:
    expanded = line.expandtabs(4)
    return LIST_MARKER.match(expanded)


def render_list(lines: list[str], start: int) -> tuple[str, int]:
    first = list_marker(lines[start])
    assert first is not None
    base_indent = len(first.group(1))
    ordered = first.group(2)[0].isdigit()
    tag = "ol" if ordered else "ul"
    items: list[str] = []
    index = start

    while index < len(lines):
        marker = list_marker(lines[index])
        if marker is None or len(marker.group(1)) != base_indent or marker.group(2)[0].isdigit() != ordered:
            break

        item_text = marker.group(3)
        task = re.match(r"^\[([ xX])\][ \t]+(.*)$", item_text)
        if task:
            checkbox = "☒" if task.group(1).lower() == "x" else "☐"
            item_text = f"{checkbox} {task.group(2)}"
        item_lines = [item_text]
        index += 1

        while index < len(lines):
            line = lines[index]
            if not line.strip():
                next_index = index + 1
                while next_index < len(lines) and not lines[next_index].strip():
                    next_index += 1
                if next_index < len(lines) and leading_spaces(lines[next_index]) > base_indent:
                    item_lines.append("")
                    index += 1
                    continue
                break

            nested_marker = list_marker(line)
            indent = leading_spaces(line)
            if nested_marker and len(nested_marker.group(1)) <= base_indent:
                break
            if indent <= base_indent:
                break

            remove_count = min(len(line) - len(line.lstrip(" \t")), base_indent + 2)
            item_lines.append(line[remove_count:])
            index += 1

        content = render_blocks(item_lines).strip()
        items.append(f"<li>{content}</li>")

    return f"<{tag}>" + "".join(items) + f"</{tag}>", index


def render_blocks(lines: list[str]) -> str:
    output: list[str] = []
    index = 0

    while index < len(lines):
        line = lines[index]
        if not line.strip():
            index += 1
            continue

        heading = HEADING.match(line)
        if heading:
            level = len(heading.group(1))
            output.append(f"<h{level}>{inline_html(heading.group(2))}</h{level}>")
            index += 1
            continue

        if HORIZONTAL_RULE.match(line):
            output.append("<hr>")
            index += 1
            continue

        if list_marker(line):
            rendered, index = render_list(lines, index)
            output.append(rendered)
            continue

        paragraph = [line.strip()]
        index += 1
        while index < len(lines):
            candidate = lines[index]
            if (
                not candidate.strip()
                or HEADING.match(candidate)
                or HORIZONTAL_RULE.match(candidate)
                or list_marker(candidate)
            ):
                break
            paragraph.append(candidate.strip())
            index += 1
        output.append(f"<p>{inline_html(' '.join(paragraph))}</p>")

    return "\n".join(output)


def main() -> int:
    source = sys.stdin.read()
    if not source.strip():
        return 2
    source = source.replace("\r\n", "\n").replace("\r", "\n")
    source = source.replace("\u2028", "\n").replace("\u2029", "\n")
    body = render_blocks(source.split("\n"))
    sys.stdout.write(
        '<!doctype html><html lang="nl"><head><meta charset="utf-8"></head>'
        f"<body>{body}</body></html>\n"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
