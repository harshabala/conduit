# Conduit M4.1 — Explicit memory export

**Status:** Approved design; implementation pending  
**Date:** 2026-08-07

## Summary

M4.1 adds a user-controlled bridge from Conduit’s existing objective/session
state to an Obsidian-compatible Markdown vault. The first slice is an explicit
snapshot export, not background capture or retrieval.

The native Swift app owns vault selection and file writing. QMD is deliberately
not a runtime dependency for this slice; it can index the exported namespace in
a later phase without changing the Markdown contract.

## Goals

- Let the user select and authorize a local Obsidian vault.
- Persist that authorization across launches with a security-scoped bookmark.
- Offer an explicit “Save to memory” action from the Work surface.
- Export a structured objective/session snapshot as human-editable Markdown.
- Keep writes local, atomic, append-only, and safe to repeat.
- Keep the format stable for future QMD indexing and retrieval.

## Non-goals

- Automatic export at session end, quit, or on a timer.
- Background screen capture or Dayflow ingestion.
- Chat transcript export.
- Raw Accessibility data, window titles, screenshots, or credentials in the
  exported file.
- QMD installation, indexing, embeddings, reranking, or MCP integration.
- LLM-authored summaries or wiki compilation.
- Overwriting, merging, or modifying existing human-authored Markdown.

## User flow

1. The user opens Settings and chooses a vault directory with a native folder
   picker.
2. Conduit stores a security-scoped bookmark for the selected directory and
   displays the selected vault’s name/path summary.
3. The user can test access or clear the saved vault authorization.
4. From Work, the user presses “Save to memory” for the active objective and
   session.
5. Conduit creates one new Markdown snapshot and reports success or a useful
   recovery message. No write occurs if the vault is not configured or access
   cannot be reacquired.

The first slice requires an active objective/session because the exported
contract is specifically an objective/session snapshot. A disabled action must
explain that the user should create or resume an objective first.

## Storage contract

Snapshots are written beneath the user-selected vault:

```text
Sources/Conduit/sessions/YYYY-MM-DD/<session-id>-<save-id>.md
```

`YYYY-MM-DD` uses the local calendar date at save time. `session-id` is the
existing Conduit session identifier. `save-id` is a short random identifier so
repeated explicit saves create distinct snapshots and never collide.

The directory is created only after the user explicitly invokes the action.
Conduit must not scatter files elsewhere in the vault.

### Frontmatter

Every generated file begins with YAML frontmatter. Values must be escaped or
quoted so arbitrary objective text cannot break the document structure.

```yaml
---
source: conduit
type: session-summary
schema: 1
session_id: ses_...
save_id: mem_...
objective_id: obj_...
created_at: 2026-08-07T12:34:56Z
started_at: 2026-08-07T11:50:00Z
ended_at: null
objective_status: active
---
```

The implementation may add a small number of stable fields, but must not put
secrets, transcript text, window titles, or raw AX content in frontmatter.

### Body

The body is deterministic for the same snapshot input and contains these
sections, in this order:

```markdown
# <objective title>

## Desired outcome
<desired outcome, or an explicit not-set marker>

## Status
<objective status and plan progress>

## Plan
- [x] Completed step
- [ ] Pending step
- [-] Skipped or blocked step, with its status label

## Session outcome
<existing structured outcome summary, or an explicit not-yet-ended marker>

## Apps used
- <deduplicated app name>
```

Only app names from the existing structured focus timeline may be included.
Window titles and secure-field content are never exported. Empty sections use a
clear marker rather than disappearing, so a reader can distinguish “not
available” from an incomplete file.

## Access and permission model

- Use `NSOpenPanel` configured for directory selection.
- Store bookmark data, not an absolute home-directory path.
- Resolve and start security-scoped access immediately before a write or access
  test; stop access on every exit path.
- Treat stale or invalid bookmarks as unavailable and ask the user to choose
  the vault again.
- Keep bookmark persistence separate from API credentials and never log the
  bookmark data or resolved path at normal log levels.
- Do not assume the user’s iCloud vault path; the selected directory is the
  source of truth.

## Write and conflict behavior

- Create parent directories as needed.
- Render the complete document in memory before touching the filesystem.
- Write through a temporary file in the destination directory, then atomically
  move it into place.
- Use a new `save-id` per explicit click. Existing files are never replaced,
  appended to, or merged.
- If rendering, authorization, directory creation, or the atomic move fails,
  report the failure and leave no partial destination file.

This append-only snapshot policy protects user edits and makes iCloud conflict
behavior straightforward. A later phase may add a deliberate managed-file
update or daily journal merge policy, but it is outside M4.1.

## Native architecture

Add a small service boundary in the native app, tentatively:

- `MemoryVaultAccess`: folder selection, bookmark persistence, access testing,
  security-scoped access lifetime.
- `MemorySnapshotRenderer`: pure transformation from existing objective/session
  models to Markdown and safe metadata.
- `MemoryBridge`: coordinates access, render, atomic write, and user-facing
  result state.

The renderer must remain filesystem-independent so it can be unit tested under
the available Swift toolchain. The bridge should depend on injectable access
and filesystem seams where needed for tests rather than requiring a real
Obsidian installation.

The Work UI owns the explicit action. Settings owns vault configuration. The
existing `ObjectiveStore`, `WorkGraphService`, and `AppSupportJSON` remain the
source of local objective/session state; M4.1 does not duplicate that state in
another database.

## Failure and privacy behavior

User-facing failures must distinguish at least:

- no vault selected;
- bookmark is stale or no longer authorized;
- selected location is not writable;
- snapshot rendering failed; and
- atomic file write failed.

Failure text must not include credentials or raw prompt contents. Logging must
use the existing redaction path for any error text that may contain sensitive
values.

## Verification

Unit tests should cover:

- deterministic rendering of frontmatter and all required body sections;
- escaping objective/outcome/plan text containing Markdown or YAML delimiters;
- omission of transcript, window title, secure-field, and credential-like data;
- stable app de-duplication and empty-state markers;
- unique destination names for repeated saves;
- atomic-write failure cleanup through an injectable filesystem seam; and
- bookmark/access failure handling through an injectable vault-access seam.

Manual acceptance on macOS with full Xcode should cover:

1. Select a temporary test vault.
2. Save an active objective twice.
3. Confirm two readable Markdown files exist under
   `Sources/Conduit/sessions/YYYY-MM-DD/`.
4. Edit the first file and save again; confirm the edit is untouched.
5. Relaunch Conduit and confirm the vault authorization can be reused.
6. Remove or deny access and confirm the UI asks for reauthorization without
   creating a partial file.

## Acceptance criteria

M4.1 is complete when:

- a user can configure a vault without hard-coded paths;
- the Work action requires an explicit click and produces one structured
  snapshot;
- repeated saves preserve earlier files and human edits;
- the generated Markdown is valid, readable, and QMD-indexable in principle;
- no disallowed content is exported;
- unit tests cover renderer and failure boundaries; and
- the manual macOS acceptance journey is documented with its environment
  limitations.

