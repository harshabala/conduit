## Security Audit History

## 2026-04-21 — Conduit
- Mode: Daily (8/10 gate)
- Findings: 7 (C: 0, H: 1, M: 4, L: 2, I: 0)
- New: 7 | Resolved: 0 | Persistent: 0
- Confidence gate: 8/10

### Key Findings
- **P0:** Gemini API key stored in UserDefaults (should be Keychain)
- **P1:** Prompt injection possible via user input and file attachments
- **P1:** Tool results not validated before adding to LLM context
- **P1:** FileTool lacks explicit path validation
- **P2:** Error messages may leak file paths
- **P2:** API key exposed in URL query parameters
