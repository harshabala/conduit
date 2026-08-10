# Conduit Runtime Protocol v1.0

**Transport:** HTTP JSON over `http://127.0.0.1:<port>`  
**Streaming:** Server-Sent Events on `POST /v1/message`  

The app runtime defaults to port `8742`. The protocol smoke script uses isolated
port `18742` by default so it cannot silently attach to a running Conduit app;
pass a different port as the first script argument when running parallel smokes.

## Authentication

Every `GET` and `POST` endpoint, including `/health`, requires either
`Authorization: Bearer <CONDUIT_SIDECAR_TOKEN>` or
`X-Conduit-Token: <CONDUIT_SIDECAR_TOKEN>`. After spawning its own sidecar, the
app also validates the nonce echoed by `/health`.

## Endpoints

### `GET /health` → `runtime.health`

```json
{
  "protocol_version": "1.0",
  "status": "ok",
  "sidecar_version": "0.2.1-secure",
  "providers": ["openai_compatible", "gemini", "hermes"]
}
```

### `GET /v1/providers` → `provider.list`

```json
{
  "identities": [
    {
      "id": "work_fast",
      "name": "Work Fast",
      "provider": "openai_compatible",
      "model": "gpt-4o-mini",
      "configured": false
    },
    {
      "id": "deep_work",
      "name": "Deep Work",
      "provider": "gemini",
      "model": "gemini-2.0-flash",
      "configured": false
    },
    {
      "id": "hermes",
      "name": "Hermes Agent",
      "provider": "hermes",
      "model": "hermes-default",
      "configured": true
    }
  ]
}
```

The `configured` value is environment-dependent; this example shows Hermes
installed.

### `POST /v1/message` → `message.send` (SSE)

Request:

```json
{
  "protocol_version": "1.0",
  "session_id": "ses_...",
  "objective_id": null,
  "identity_id": "work_fast",
  "computer_use": false,
  "run_id": null,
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

`run_id` is optional. Conduit sends a run ID only for an approved, one-shot
computer-use run so lifecycle events can be correlated. The ID contains no raw
prompt or screenshot data.

Credentials are **request-scoped**. Sidecar must not persist them.

SSE events (one JSON object per `data:` line):

| type | payload |
|------|---------|
| `assistant.delta` | `{ "text": "..." }` |
| `assistant.completed` | `{ "text": "full text" }` |
| `runtime.error` | `{ "code": "...", "message": "..." }` |
| `agent.event` | Redacted computer-use lifecycle event; see below |
| `done` | `{}` |

`agent.event` payload:

```json
{
  "run_id": "cu_...",
  "phase": "started",
  "session_id": "ses_...",
  "objective_id": null,
  "prompt_hash": "...",
  "target_app": null,
  "summary": "Computer-use run started",
  "revocation_reason": null
}
```

The sidecar may emit `requested`, `previewed`, `approved`, `started`,
`completed`, `cancelled`, `blocked`, or `failed`. `target_app` is optional on
the wire; the native client may fill it from its already-approved focus
context. Payloads are bounded and
redacted: raw prompts, screenshots, credentials, and window titles are never
included. Clients must ignore unknown SSE event types and continue consuming
the stream.

Secrets must never appear in error messages or logs.

### `POST /v1/agent/cancel` → `agent.cancel`

This authenticated, local-only endpoint is used by the native Stop control to
cancel an owned computer-use process. It accepts only the opaque run ID that
Conduit minted for the current approved run:

```json
{ "run_id": "cu_..." }
```

The response is always bounded and does not expose process details:

```json
{ "ok": true, "cancelled": true }
```

Cancellation is best effort at the process boundary; the native client records
the user-visible cancellation immediately and the sidecar terminates the
owned process group when it is still active.

## Status codes

- `200` streaming body
- `400` invalid request
- `502` upstream provider error (also may stream `runtime.error`)
- `503` sidecar not ready
