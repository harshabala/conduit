# Brand — Conduit

**Status:** active  
**Product:** Persistent macOS work companion  
**Design source:** `DESIGN.md` via `npx getdesign@latest add x.ai` (xAI-inspired monochrome)

**Voice:** Calm, precise, engineered. Never hype. Prefer verbs: “Continue”, “Save key”, “Try again”.

## Palette (xAI-inspired, dark-first)

| Token | Value | Use |
|-------|-------|-----|
| `canvas` | `#0A0A0A` | Rail / window |
| `canvasSoft` | `#1A1C20` | Tracks, fields, hover |
| `canvasCard` | `#191919` | Cards |
| `hairline` | `#212327` | Dividers, borders |
| `ink` | `#FFFFFF` | Primary text |
| `body` | `#DADADF` | Secondary text |
| `mute` | `#7D8187` | Captions, mono eyebrows |
| `primary` | `#FFFFFF` | Filled pill CTAs |
| `onPrimary` | `#0A0A0A` | Text on filled pills |
| `outline` | `white @ 25%` | Outline pills |
| `accentSunset` | `#FF7A17` | Warning / rare accent only |

Canonical tokens: root `DESIGN.md`. Implementation: `ConduitTheme.swift`.

## Typography

- **UI:** SF Pro weight 400–500 (Universal Sans substitute)
- **Mono captions:** SF Mono, uppercase, +1.2 tracking (Geist Mono substitute)
- **Hierarchy:** Title ~18–22 regular · Body 13 · Caption mono 10–11

## Shape

- **Interactive:** pill (`999`) only for buttons / tabs / chips  
- **Cards / fields:** 8pt  
- No shadows; hairline elevation only  

## Motion

- Press: scale 0.97, ~140ms ease-out  
- No entrance animation on rail reopen  
- Respect reduced motion  

## Voice examples

| Bad | Good |
|-----|------|
| Configure your AI identity credentials | Add a key to start chatting |
| Runtime sidecar unhealthy | Can't reach the local runtime - restart it |
| There is currently no data | Ask anything about your work |
