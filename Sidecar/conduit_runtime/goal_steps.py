"""Production step kinds for the goal engine: research, artefacts, CV variants, owner questions.

Every kind states its risk floor. Nothing here talks to the network itself; research kinds go through a
provider adapter (providers.py), and only the fake adapter ships. A step that would use a networked adapter
must be planned at an approval tier, so the owner approves it through the app's approval flow first.
"""

from __future__ import annotations

import csv
import io
import json
import re
import zipfile
from pathlib import Path
from typing import Any, Dict, List
from xml.sax.saxutils import escape

try:
    from cv_variants import plan_variant
    from goals import PlanError, StepContext, StepKind
    from providers import LINK_STATES, FakeListingProvider
except ImportError:  # imported as a package
    from conduit_runtime.cv_variants import plan_variant  # type: ignore
    from conduit_runtime.goals import PlanError, StepContext, StepKind  # type: ignore
    from conduit_runtime.providers import LINK_STATES, FakeListingProvider  # type: ignore

COLUMNS = ["title", "company", "location", "link", "source", "date_found", "last_checked", "status"]
MAX_LIMIT = 100


def default_providers() -> Dict[str, Any]:
    return {"fake": FakeListingProvider()}


# --- helpers -----------------------------------------------------------------------------------


def _is_web_link(link: Any) -> bool:
    return isinstance(link, str) and re.match(r"^https?://[^/\s]+", link) is not None and len(link) <= 2000


def _clean(text: Any, limit: int) -> str:
    return re.sub(r"[\x00-\x08\x0b-\x1f]", "", str(text or ""))[:limit]


def _load_rows(ctx: StepContext, rel: str) -> List[Dict[str, Any]]:
    data = json.loads(ctx.read(rel))
    if not isinstance(data, list):
        raise ValueError(f"{rel} must hold a list of rows")
    return data


def _provider_risk(params: Dict[str, Any], providers: Dict[str, Any]) -> str:
    name = params.get("provider", "fake")
    provider = providers.get(name)
    if provider is None:
        raise PlanError(f"unknown provider: {name!r}")
    return "R3" if getattr(provider, "network", True) else "R1"


# --- research ----------------------------------------------------------------------------------


def _research_listings(ctx: StepContext) -> str:
    profile = json.loads(ctx.read(ctx.step["reads"][0]))
    limit = int(ctx.params.get("limit", 20))
    if not 1 <= limit <= MAX_LIMIT:
        raise ValueError("limit out of range")
    provider = ctx.provider(ctx.params.get("provider", "fake"))
    rows, seen = [], set()
    for raw in provider.search_listings(profile, limit):
        link = raw.get("link")
        if not _is_web_link(link) or link in seen or not raw.get("title") or not raw.get("company"):
            continue  # a row without a real web link cannot be verified, so it is not kept
        seen.add(link)
        rows.append(
            {
                "title": _clean(raw["title"], 200),
                "company": _clean(raw["company"], 200),
                "location": _clean(raw.get("location"), 200),
                "link": link,
                "description": _clean(raw.get("description"), 4000),
                "source": provider.name,
                "date_found": ctx.today,
                "last_checked": ctx.today,
                "status": "open",
            }
        )
    ctx.write(ctx.step["writes"][0], json.dumps(rows, indent=1))
    return f"{len(rows)} listing(s) from {provider.name}"


def _research_recheck(ctx: StepContext) -> str:
    rel = ctx.step["reads"][0]
    rows = _load_rows(ctx, rel)
    provider = ctx.provider(ctx.params.get("provider", "fake"))
    changed = 0
    for row in rows:
        if row.get("status") != "open":
            continue  # closed and dead rows stay marked; nothing is deleted
        state = provider.check_link(row["link"])
        if state not in LINK_STATES:
            state = "dead"
        row["last_checked"] = ctx.today
        if state != "open":
            row["status"] = state
            changed += 1
    ctx.write(ctx.step["writes"][0], json.dumps(rows, indent=1))
    return f"{changed} row(s) marked closed or dead"


# --- artefacts ---------------------------------------------------------------------------------


def write_xlsx(rows: List[Dict[str, Any]]) -> bytes:
    """Minimal valid .xlsx (one sheet, inline strings) using only the standard library."""

    def col(i: int) -> str:
        return chr(ord("A") + i)

    def cell(ref: str, value: Any) -> str:
        return f'<c r="{ref}" t="inlineStr"><is><t xml:space="preserve">{escape(_clean(value, 5000))}</t></is></c>'

    lines = [COLUMNS] + [[r.get(c, "") for c in COLUMNS] for r in rows]
    sheet_rows = "".join(
        f'<row r="{n}">' + "".join(cell(f"{col(i)}{n}", v) for i, v in enumerate(vals)) + "</row>"
        for n, vals in enumerate(lines, start=1)
    )
    parts = {
        "[Content_Types].xml": '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
        "_rels/.rels": '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        "xl/workbook.xml": '<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Listings" sheetId="1" r:id="rId1"/></sheets></workbook>',
        "xl/_rels/workbook.xml.rels": '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
        "xl/worksheets/sheet1.xml": f'<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>{sheet_rows}</sheetData></worksheet>',
    }
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, body in parts.items():
            z.writestr(name, body)
    return buf.getvalue()


def write_csv(rows: List[Dict[str, Any]]) -> str:
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(COLUMNS)
    for r in rows:
        # A leading = + - @ would be read as a formula by spreadsheet apps.
        w.writerow([("'" + v) if v[:1] in "=+-@" else v for v in (_clean(r.get(c, ""), 5000) for c in COLUMNS)])
    return out.getvalue()


def _artefact_spreadsheet(ctx: StepContext) -> str:
    rows = _load_rows(ctx, ctx.step["reads"][0])
    target = ctx.step["writes"][0]
    if target.endswith(".xlsx"):
        path = ctx._resolve(target, ctx.step["writes"], "writes")
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + ".tmp")
        tmp.write_bytes(write_xlsx(rows))
        tmp.replace(path)
    elif target.endswith(".csv"):
        ctx.write(target, write_csv(rows))
    else:
        raise ValueError("spreadsheet must be written to a .xlsx or .csv path")
    return f"{len(rows)} row(s) written to {target}"


# --- profile, CV variants, owner steps ---------------------------------------------------------


def _slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:40] or "listing"


def _cv_variants(ctx: StepContext) -> str:
    base_cv = ctx.read("base-cv.txt")
    rows = _load_rows(ctx, "listings.json")
    cap = min(int(ctx.params.get("max_variants", 20)), MAX_LIMIT)
    index = []
    for n, row in enumerate([r for r in rows if r.get("status") == "open"][:cap], start=1):
        plan = plan_variant(base_cv, row)
        if plan["unsupported"]:
            raise ValueError(f"refused: variant for {row['company']} has lines not in the base CV")
        stem = f"cv/{n:02d}-{_slug(row['company'] + ' ' + row['title'])}"
        ctx.write(stem + ".txt", plan["variant"])
        ctx.write(stem + ".diff", plan["diff"])
        ctx.write(stem + ".note.txt", plan["note"] + "\n")
        index.append({"company": row["company"], "title": row["title"], "link": row["link"], "files": stem + ".*"})
    ctx.write("cv/index.json", json.dumps(index, indent=1))
    return f"{len(index)} variant plan(s); every line traces to the base CV"


def _owner_ask(ctx: StepContext) -> str:
    ctx.write(ctx.step["writes"][0], f"{ctx.answer}\n")
    return "recorded answer"


def _profile_merge(ctx: StepContext) -> str:
    profile = json.loads(ctx.read("profile.json"))
    merged = []

    def answer(rel: str):
        return ctx.read(rel).strip() if rel in ctx.step["reads"] and ctx.exists(rel) else ""

    for field, rel in (("target_roles", "answers/roles.txt"), ("locations", "answers/locations.txt")):
        text = answer(rel)
        if text:
            profile[field] = [p.strip() for p in re.split(r"[,\n;]", text) if p.strip()]
            merged.append(field)
    ctx.write("profile.json", json.dumps(profile, indent=1))
    cv = answer("answers/base-cv.txt")
    if cv:
        ctx.write("base-cv.txt", cv + "\n")
        merged.append("base_cv")
    return "merged " + (", ".join(merged) or "nothing")


def _owner_review(ctx: StepContext) -> str:
    ctx.write(ctx.step["writes"][0], f"owner note: {ctx.answer}\n")
    return "review recorded"


def _review_question(files: Path, step: Dict[str, Any]) -> str:
    try:
        rows = json.loads((files / "listings.json").read_text(encoding="utf-8"))
        open_rows = sum(1 for r in rows if r.get("status") == "open")
        variants = len(json.loads((files / "cv" / "index.json").read_text(encoding="utf-8")))
    except (OSError, ValueError):
        return "Review the listings and CV variants in the goal folder."
    return f"Review {open_rows} listings and {variants} CV variants (open the goal folder), then reply."


STEP_KINDS: Dict[str, StepKind] = {
    "research.listings": StepKind(_research_listings, "R1", min_risk_for=_provider_risk),
    # Re-checking links is network traffic in production, so it is always an approval-tier step.
    "research.recheck": StepKind(_research_recheck, "R3", min_risk_for=_provider_risk),
    "artefact.spreadsheet": StepKind(_artefact_spreadsheet, "R1"),
    "cv.variants": StepKind(_cv_variants, "R1"),
    "owner.ask": StepKind(_owner_ask, "R0", asks_owner=True),
    "profile.merge": StepKind(_profile_merge, "R1"),
    "owner.review": StepKind(_owner_review, "R0", asks_owner=True, describe=_review_question),
}


# --- planning templates ------------------------------------------------------------------------


def plan_find_roles(profile: Dict[str, Any], limit: int = 20, provider: str = "fake") -> Dict[str, Any]:
    """Plan for 'Find PM roles': ask for what the profile lacks, research, spreadsheet, CV variants, review."""
    steps: List[Dict[str, Any]] = []
    answer_reads: List[str] = []

    def ask(title: str, question: str, rel: str) -> None:
        steps.append(
            {
                "kind": "owner.ask",
                "title": title,
                "reads": [],
                "writes": [rel],
                "risk": "R0",
                "params": {"question": question},
            }
        )
        answer_reads.append(rel)

    if not profile.get("target_roles"):
        ask("Ask which roles", "Which roles should I look for?", "answers/roles.txt")
    if not profile.get("locations"):
        ask("Ask where", "Where can you work? (cities, or Remote)", "answers/locations.txt")
    if not str(profile.get("base_cv") or "").strip():
        ask("Ask for your CV", "Paste your base CV text.", "answers/base-cv.txt")
    if answer_reads:
        steps.append(
            {
                "kind": "profile.merge",
                "title": "Add your answers to the profile",
                "reads": ["profile.json", *answer_reads],
                "writes": ["profile.json", "base-cv.txt"],
                "risk": "R1",
                "params": {},
            }
        )
    steps += [
        {
            "kind": "research.listings",
            "title": "Find matching listings",
            "reads": ["profile.json"],
            "writes": ["listings.json"],
            "risk": "R1",
            "params": {"provider": provider, "limit": limit},
        },
        {
            "kind": "artefact.spreadsheet",
            "title": "Write the listings spreadsheet",
            "reads": ["listings.json"],
            "writes": ["listings.xlsx"],
            "risk": "R1",
            "params": {},
        },
        {
            "kind": "cv.variants",
            "title": "Plan a CV variant per listing",
            "reads": ["base-cv.txt", "listings.json"],
            "writes": ["cv/"],
            "risk": "R1",
            "params": {"max_variants": limit},
        },
        {
            "kind": "owner.review",
            "title": "Review listings and CV variants",
            "reads": ["listings.json", "cv/index.json"],
            "writes": ["review.txt"],
            "risk": "R0",
            "params": {"question": "Review the listings and CV variants."},
        },
    ]
    inputs = {
        "profile.json": json.dumps(
            {k: profile.get(k) for k in ("target_roles", "locations", "salary_floor", "constraints")}, indent=1
        ),
        "base-cv.txt": str(profile.get("base_cv") or ""),
    }
    return {"title": "Find PM roles", "steps": steps, "inputs": inputs}
