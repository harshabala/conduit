# Agent log

## 2026-11-23 — shell copy and empty-state affordances

Branch `agent/north-star`. With no objective, New objective stays open above the Find PM roles demo card. The identity chip is an outline control that opens Settings and says switching is there. Onboarding says a key is optional; Skip and Continue without a key remain. Safety copy shows `RiskClass.policyBannerText` in plain words, including blocked high-risk actions, shell commands, and password fields. Disabled Send uses a light glyph on the canvas, not a dark glyph on a dark fill. Agent and computer-use switches live only in Settings. No light mode. No screen viewed. No app launched.

Verified before commit: `CONDUIT_NO_LAUNCH=1 ./scripts/verify.sh` exit 0. Sidecar 70 passed. Swift 83 passed, 0 failed. Protocol smoke passed.

Commit: 674af09c5dec33cfb93c13fd19b834d8ebf855d7

## 2026-11-18 — tab grounding from a consented snapshot

Branch `agent/north-star`. A question about open tabs is answered from the last consented snapshot only. Each line cites that tab's URL. A reply that cites a URL which was not read is replaced by a refusal. No model, no browser launch, no real tabs. Not scenario 3 and not a scoring point.

Verified before commit: `CONDUIT_NO_LAUNCH=1 ./scripts/verify.sh` exit 0. Sidecar 70 passed. Swift 83 passed, 0 failed (was 80; plus TabGroundingTests 3). Protocol smoke passed. No screen viewed. No browser launched.

Commit: bd9d09d4327d8ab14c2bf2a840d92bd395099a3a
