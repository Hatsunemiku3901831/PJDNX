"""Check the document skeleton: root entries, domain cards, local links, ownership and size."""

import re
from collections import Counter
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "PROJECT"
REQUIREMENTS = PROJECT / "IOS_A1_INTEGRATION.md"
CARDS = ROOT / "docs/cards"
TRUNK = ("AGENTS.md", "Harness.md", "README.md")
HANDOFFS = ("HANDOFF.md", "HANDOFF2.md")
FOLDERS = ("MODS", "PROJECT", "docs", "features", "native", "pjdios", "private", "profiles", "tests", "tools")
LINE_LIMIT = 300
OWNERSHIP = "## 归属"
LINK = re.compile(r"\[[^\]\n]*\]\(([^)\n]+)\)")


def main():
    cards = sorted(CARDS.glob("*.md"))
    topics = sorted(PROJECT.glob("*/**/*.md"))
    trunk = [ROOT / name for name in TRUNK]
    handoffs = []
    if PROJECT.is_dir():
        trunk.extend([ROOT / "PLAN.md", REQUIREMENTS])
        handoffs = [ROOT / name for name in HANDOFFS]
    units = code_units()
    errors = [
        *layout_errors(),
        *link_errors([*trunk, *handoffs, *cards, *topics]),
        *routing_errors(cards, topics),
        *ownership_errors(cards, units),
        *size_errors([*trunk, *cards]),
    ]
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"PASS {len(cards)} domain cards, {len(topics)} topics, {len(units)} owned code units")


def layout_errors():
    """The root keeps the agreed entries. PROJECT holds the requirements and one folder per domain."""
    allowed = {"LICENSE", "PLAN.md", *TRUNK, *HANDOFFS, *FOLDERS}
    for entry in visible(ROOT):
        if entry.name not in allowed:
            yield f"unexpected root entry {entry.name}"
    if len(list(CARDS.glob("*.md"))) != 10:
        yield "expected ten domain cards"
    if PROJECT.is_dir():
        for entry in visible(PROJECT):
            if entry != REQUIREMENTS and not (entry.is_dir() and (CARDS / (entry.name + ".md")).is_file()):
                yield f"{relative(entry)} has no domain card"


def link_errors(documents):
    for doc in documents:
        for number, target in local_links(doc, lines(doc)):
            if not PROJECT.is_dir() and (target in {ROOT / n for n in (*HANDOFFS, "PLAN.md")} or
                    any(target.is_relative_to(base) for base in (PROJECT, ROOT / "private", ROOT / "docs/handoffbackup"))):
                continue
            if not target.exists():
                yield f"{relative(doc)}:{number} missing {target}"


def routing_errors(cards, topics):
    """Harness.md routes to every card, and each card lists every topic in its folder."""
    entry = ROOT / "Harness.md"
    routed = {target for _, target in local_links(entry, lines(entry))}
    for card in cards:
        if card not in routed:
            yield f"Harness.md does not route to {relative(card)}"
        listed = {target for _, target in local_links(card, lines(card))}
        for topic in topics:
            if topic.is_relative_to(PROJECT / card.stem) and topic not in listed:
                yield f"{relative(card)} does not list {relative(topic)}"


def ownership_errors(cards, units):
    """Every source file or folder appears in the ownership table of exactly one card."""
    owners = Counter()
    for card in cards:
        owners.update(units & {target for _, target in local_links(card, ownership_section(card))})
    for unit in sorted(units - set(owners)):
        yield f"no domain card owns {relative(unit)}"
    for unit in sorted(unit for unit, count in owners.items() if count > 1):
        yield f"{owners[unit]} domain cards own {relative(unit)}"


def size_errors(documents):
    for doc in documents:
        count = len(lines(doc))
        if count > LINE_LIMIT:
            yield f"{relative(doc)} has {count} lines, limit {LINE_LIMIT}"


def code_units():
    """Top-level modules, tests, tools and profile tables, plus source folders that hold files."""
    units = {p for p in (ROOT / "pjdios").glob("*.py") if p.name != "__init__.py"}
    units.update((ROOT / "tests").glob("test_*.py"))
    units.update((ROOT / "tests").glob("*.cjs"))
    for pattern in ("*/*.tsv", "*/*.json", "*/*/*.tsv", "*/*/*.json"):
        units.update((ROOT / "profiles").glob(pattern))
    units.update(p for p in visible(ROOT / "tools") if not p.name.startswith("_"))
    for folder in ("pjdios", "native", "tests", "features"):
        for entry in visible(ROOT / folder):
            if entry.is_dir() and not entry.name.startswith("_") and any(p.is_file() for p in entry.rglob("*")):
                units.add(entry)
    return units


def ownership_section(card):
    text = lines(card)
    start = text.index(OWNERSHIP) + 1
    end = next((i for i in range(start, len(text)) if text[i].startswith("## ")), len(text))
    return [""] * start + text[start:end]


def local_links(doc, text):
    for number, line in enumerate(text, 1):
        for match in LINK.finditer(line):
            url = urlsplit(match[1])
            if not url.scheme and not url.netloc and url.path:
                yield number, (doc.parent / unquote(url.path)).resolve()


def lines(doc):
    return doc.read_text(encoding="utf-8").splitlines()


def visible(folder):
    return sorted(p for p in folder.iterdir() if not p.name.startswith("."))


def relative(path):
    return path.relative_to(ROOT).as_posix()


if __name__ == "__main__":
    main()
