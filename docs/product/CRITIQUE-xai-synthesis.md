# Critique synthesis — xAI DESIGN.md vs Conduit shell

**Date:** 2026-08-03  
**Design source:** `npx getdesign@latest add x.ai` → root `DESIGN.md`  
**Agent reports:**  
- `CRITIQUE-xai-work-chat-onboarding.md` (pre-fix score ~6/20)  
- `CRITIQUE-xai-actions-settings-super.md` (pre-fix ~4/10)

## Pre-fix consensus (P0)

| Finding | Fix applied |
|---------|-------------|
| Teal brand accent | Removed; primary = white on near-black |
| Primary CTA teal rect | White filled **pill** |
| Secondary muted rect | Outline **pill** (white @ 25%) |
| Adaptive light dual-theme | Forced dark canvas chrome (NSPanel darkAqua) |
| Shadows on tabs | Removed; hairline only |
| Multi-color rail chrome | Monochrome + mono captions |
| Orange approval wash as brand | Neutral banner; sunset only as semantic warning dots |

## Surfaces after fix

| Surface | Target look |
|---------|-------------|
| Rail chrome | Canvas `#0a0a0a`, outline mark, mono status, white segment pill |
| Onboarding | Outline bolt, mono eyebrow, weight-regular titles |
| Chat | Outline chips, soft field, white send / red stop |
| Work | Outline/filled selection pills |
| Actions | Mono section titles, outline small actions, approval pills |
| Settings | Mono section eyebrows, white primary save |
| Advanced | Mono eyebrow, sparse cards |

## Remaining P1 (non-blocking)

- Global weight: many `.semibold` leftovers (xAI prefers 400) — partial pass
- WorkView plan step colors still use success green heavily
- Universal Sans not bundled (SF Pro substitute documented)
- Geist Mono not bundled (SF Mono substitute)

## Verification

- `scripts/build.sh` + relaunch with bundled cua-driver/hermes
