# Provider notes: what the owner must check before a real adapter is written

Status 2026-11-17: only `FakeListingProvider` (fixtures, no network) exists. Nothing below has been checked;
no claim is made about what any provider allows. The adapter interface is `ListingProvider` in
`Sidecar/conduit_runtime/providers.py`: `search_listings(profile, limit)`, `check_link(link)`, plus a `network` flag.
A networked adapter makes `research.listings` and `research.recheck` approval-tier (R3) steps automatically.

## For each candidate provider (Grok subscription, NotebookLM, a job-search API, a browser-driven session)
1. Programmatic access: is there an official API or CLI that the subscription covers, or only a web page?
   Are automated clients allowed by the terms of service? Does automating the web page risk the account?
2. Authentication: how is the key or session created, where is it stored (must be the Keychain), and can the owner revoke it?
3. Cost and limits: price per call, rate limits, per-day caps, what happens at the limit.
4. Data sent: what leaves the Mac (target roles and locations only? the CV text must not be sent unless the owner agrees).
   Retention and training use of what is sent.
5. Result quality: do rows carry a real, stable listing URL and a posted date? How is "closed" detected (status field, 404, redirect)?
6. Re-check: does a link check mean fetching the employer page directly (network traffic to third-party sites, needs approval) or asking the provider?
7. Failure modes: partial results, duplicates, stale cache, CAPTCHAs (Conduit never solves these).

## NotebookLM / audio (workstream 7, not started)
Unknown: whether any programmatic route exists other than its web page; whether audio overviews can be generated or downloaded
automatically; whether notebooks can be created and sources added without the browser. If none, plan options are driving the page
with the owner watching, or another text-to-speech route the owner already has.

## Rules any adapter must keep
Never enter passwords; sign-in is the owner's. Never apply or submit. Keys only in the Keychain. Add the adapter to the provider
registry with an honest `network` flag, and write tests against recorded fixtures, not the live service.
