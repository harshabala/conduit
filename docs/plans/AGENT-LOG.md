# Agent log

## 2026-11-18 — tab grounding from a consented snapshot

Branch `agent/north-star`. A question about open tabs is answered from the last consented snapshot only. Each line cites that tab's URL. A reply that cites a URL which was not read is replaced by a refusal. No model, no browser launch, no real tabs. Not scenario 3 and not a scoring point.

Verified before commit: `CONDUIT_NO_LAUNCH=1 ./scripts/verify.sh` exit 0. Sidecar 70 passed. Swift 83 passed, 0 failed (was 80; plus TabGroundingTests 3). Protocol smoke passed. No screen viewed. No browser launched.

Commit: bd9d09d4327d8ab14c2bf2a840d92bd395099a3a
