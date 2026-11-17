"""Provider adapter interface for research steps, plus the fake adapter used by every test.

A real adapter (a search API, a browser-driven session, a subscription service) must be written
only after the owner has checked what that provider allows: see docs/provider-notes.md.
Nothing in this module touches the network.
"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Protocol

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "listings.json"
LINK_STATES = ("open", "closed", "dead")


class ListingProvider(Protocol):
    """What research steps need from a provider."""

    name: str
    # True if using this adapter sends data off the machine. Steps that use it are planned at
    # an approval tier (see goal_steps); the fake adapter is False.
    network: bool

    def search_listings(self, profile: Dict[str, Any], limit: int) -> List[Dict[str, Any]]:
        """Rows with title, company, location, link (http/https) and optional description."""
        ...

    def check_link(self, link: str) -> str:
        """One of LINK_STATES: 'open', 'closed' (listing gone or filled) or 'dead' (link broken)."""
        ...


class FakeListingProvider:
    """Serves fixtures from disk. ``link_states`` overrides per-link results (tests flip these)."""

    name = "fake"
    network = False

    def __init__(self, fixtures: Optional[List[Dict[str, Any]]] = None, link_states: Optional[Dict[str, str]] = None):
        self.rows = fixtures if fixtures is not None else json.loads(FIXTURES.read_text(encoding="utf-8"))
        self.link_states = dict(link_states or {})
        self.search_calls = 0
        self.check_calls: List[str] = []

    def search_listings(self, profile: Dict[str, Any], limit: int) -> List[Dict[str, Any]]:
        self.search_calls += 1
        roles = [r.lower() for r in profile.get("target_roles") or []]
        places = [p.lower() for p in profile.get("locations") or []]
        out = []
        for row in self.rows:
            title, loc = row["title"].lower(), row["location"].lower()
            if roles and not any(r in title or title in r or r.split()[-1] in title for r in roles):
                continue
            if places and not any(p in loc or loc == "remote" for p in places):
                continue
            out.append({k: row[k] for k in ("title", "company", "location", "link", "description") if k in row})
            if len(out) >= limit:
                break
        return out

    def check_link(self, link: str) -> str:
        self.check_calls.append(link)
        if link in self.link_states:
            return self.link_states[link]
        for row in self.rows:
            if row["link"] == link:
                return row.get("state", "open")
        return "dead"


def today() -> str:
    return time.strftime("%Y-%m-%d", time.gmtime())
