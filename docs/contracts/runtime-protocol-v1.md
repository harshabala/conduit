# Conduit Runtime Protocol v1.0

**Transport:** HTTP JSON over `http://127.0.0.1:<port>`  
**Streaming:** Server-Sent Events on `POST /v1/message`  

The app runtime defaults to port `8742`. The protocol smoke script uses isolated
port `18742` by default so it cannot silently attach to a running Conduit app;
pass a different port as the first script argument when running parallel smokes.

## Endpoints

### `GET /health` → `runtime.health`

```json
{
  "protocol_version": "1.0",
  "status": "ok",
  "sidecar_version": "0.1.0",
  "providers": ["openai_compatible", "gemini"]
}
```

`/health` is polled every 5 s by the app and must stay cheap: it never probes the
Hermes / computer-use engines (those spawn subprocesses). A `nonce` field is added
when the app set `CONDUIT_SIDECAR_NONCE` at spawn.

### `GET /v1/super/status`

Hermes, computer-use and Dayflow status. Engine probes are cached for 30 s
(`SUPER_STATUS_TTL`); `?refresh=1` bypasses the cache, and `POST /v1/super/cua/install`
invalidates it. `/v1/providers` reads the same cache for the Hermes `configured` flag.

### `GET /v1/providers` → `provider.list`

```json
{
  "identities": [
    {
      "id": "work_fast",
      "name": "Work Fast",
      "provider": "openai_compatible",
      "model": "gpt-4o-mini",
      "configured": true
    },
    {
      "id": "deep_work",
      "name": "Deep Work",
      "provider": "gemini",
      "model": "gemini-2.0-flash",
      "configured": false
    }
  ]
}
```

### `POST /v1/message` → `message.send` (SSE)

Request:

```json
{
  "protocol_version": "1.0",
  "session_id": "ses_...",
  "objective_id": null,
  "identity_id": "work_fast",
  "messages": [
    { "role": "user", "content": "Hello" }
  ],
  "credentials": {
    "openai_api_key": "...",
    "openai_base_url": "https://api.openai.com/v1",
    "gemini_api_key": "..."
  }
}
```

Credentials are **request-scoped**. Sidecar must not persist them.

SSE events (one JSON object per `data:` line):

| type | payload |
|------|---------|
| `assistant.delta` | `{ "text": "..." }` |
| `assistant.completed` | `{ "text": "full text" }` |
| `runtime.error` | `{ "code": "...", "message": "..." }` |
| `done` | `{}` |

Secrets must never appear in error messages or logs.

## Status codes

- `200` streaming body
- `400` invalid request
- `502` upstream provider error (also may stream `runtime.error`)
- `503` sidecar not ready
