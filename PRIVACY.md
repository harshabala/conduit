# Privacy

Conduit is local-first and has no telemetry, analytics or crash reporting.

- **Stays on your Mac:** objectives, plans, sessions and action history (JSON in `~/Library/Application Support/Conduit/`), API keys (Keychain), and the sidecar log (`Logs/sidecar.log`, secrets redacted).
- **Sent to third parties, only when you chat:** your messages and the context you attach go to the provider you configured (OpenAI-compatible endpoint or Google Gemini) using your own key. Hermes, when enabled, runs locally and may contact its own configured providers. Their privacy terms apply.
- **Focus sensing** reads the frontmost app and window title for Work Mode, never secure-field content, and can be paused or excluded per app.
- **Deleting data:** remove the `Conduit` folder in Application Support and the `Conduit` entries in Keychain Access.
