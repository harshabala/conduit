"""Deterministic CV variant planning. No model, no network, and no invented experience.

A variant only ever reorders lines that already exist in the base CV. ``find_unsupported`` is the
guard any future (model-written) variant must also pass: every non-empty line has to be traceable
to a line of the base CV, or it is refused.
"""

from __future__ import annotations

import difflib
import re
from typing import Any, Dict, List

STOPWORDS = frozenset(
    """a an and are as at be but by for from has have in into is it its of on or our out the their this to
    we will with you your work working role team teams ability across within about all can who that they
    year years experience including such not more per using use new""".split()
)
_TOKEN = re.compile(r"[a-z][a-z0-9+#.\-]{1,}")


def _norm(line: str) -> str:
    return re.sub(r"\s+", " ", line.strip()).lower()


def keywords(listing: Dict[str, Any], limit: int = 25) -> List[str]:
    """Most frequent meaningful words of title (weighted) and description, stable order."""
    counts: Dict[str, int] = {}
    order: List[str] = []
    for weight, text in ((3, listing.get("title", "")), (1, listing.get("description", ""))):
        for tok in _TOKEN.findall(str(text).lower()):
            tok = tok.strip(".-")
            if len(tok) < 3 or tok in STOPWORDS:
                continue
            if tok not in counts:
                order.append(tok)
            counts[tok] = counts.get(tok, 0) + weight
    first = {t: i for i, t in enumerate(order)}
    return sorted(order, key=lambda t: (-counts[t], first[t]))[:limit]


def _has_word(text: str, word: str) -> bool:
    return re.search(r"(?<![a-z0-9])" + re.escape(word) + r"(?![a-z0-9])", text.lower()) is not None


def _is_heading(line: str) -> bool:
    s = line.strip()
    if not s or len(s) > 40 or s.endswith("."):
        return False
    return s.startswith("#") or s.endswith(":") or (s.isupper() and any(c.isalpha() for c in s))


def parse_sections(cv: str) -> List[Dict[str, Any]]:
    """[{name, heading (line or None), lines}]; text before the first heading is the 'Header' section."""
    sections: List[Dict[str, Any]] = [{"name": "Header", "heading": None, "lines": []}]
    for line in cv.splitlines():
        if _is_heading(line):
            sections.append({"name": line.strip().strip("#:").strip() or "Section", "heading": line, "lines": []})
        else:
            sections[-1]["lines"].append(line)
    return sections


def find_unsupported(variant: str, base_cv: str) -> List[str]:
    """Lines of ``variant`` that are not a line of ``base_cv`` (whitespace and case ignored)."""
    known = {_norm(line) for line in base_cv.splitlines() if line.strip()}
    return [line for line in variant.splitlines() if line.strip() and _norm(line) not in known]


def plan_variant(base_cv: str, listing: Dict[str, Any]) -> Dict[str, Any]:
    kws = keywords(listing)
    present = [k for k in kws if _has_word(base_cv, k)]
    missing = [k for k in kws if k not in present]
    sections = parse_sections(base_cv)

    def score(lines: List[str]) -> int:
        return sum(1 for k in present if _has_word("\n".join(lines), k))

    # Header stays first; other sections by keyword matches, ties keep the original order.
    body = sorted(range(1, len(sections)), key=lambda i: (-score(sections[i]["lines"]), i))
    new_order = [0] + body
    moved = [sections[i]["name"] for pos, i in enumerate(new_order) if pos != i and score(sections[i]["lines"]) > 0]

    emphasised = 0
    out: List[str] = []
    for i in new_order:
        sec = sections[i]
        lines = sec["lines"]
        if i != 0:
            hits = [ln for ln in lines if ln.strip() and any(_has_word(ln, k) for k in present)]
            rest = [ln for ln in lines if ln not in hits]
            if hits and rest and hits != lines[: len(hits)]:
                emphasised += len(hits)
                lines = hits + rest
        if sec["heading"] is not None:
            out.append(sec["heading"])
        out.extend(lines)
    variant = "\n".join(out).rstrip("\n") + "\n"
    base_norm = base_cv.rstrip("\n") + "\n"

    diff = "".join(
        difflib.unified_diff(
            base_norm.splitlines(keepends=True), variant.splitlines(keepends=True), "base-cv", "variant", n=1
        )
    )
    notes = [f"Keywords from the listing already in your CV: {', '.join(present) or 'none'}."]
    notes.append(
        f"Sections moved up because they match the listing: {', '.join(moved)}."
        if moved
        else "Section order unchanged."
    )
    if emphasised:
        notes.append(f"{emphasised} matching line(s) moved to the top of their section.")
    notes.append(
        f"Not in your CV, so not added: {', '.join(missing) or 'none'}. Add them yourself only if they are true."
    )
    return {
        "variant": variant,
        "diff": diff,
        "note": " ".join(notes),
        "keywords_present": present,
        "keywords_missing": missing,
        "unsupported": find_unsupported(variant, base_cv),
    }
