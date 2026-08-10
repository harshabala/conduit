# M4 Status — Agent presence, Work Journal, safety, and explicit memory

**Date:** 2026-08-10  
**Status:** Native alpha integration in progress; core contracts and the visible
rail experience are implemented.

## Delivered in this phase

- Procedural Conduit mark with default, active, thinking, responding, and
  offline states; reduced-motion behavior; menu-bar and rail parity.
- Bottom-left presence dock with truthful labels, animated state changes,
  computer-use target identity, Stop, and Work Journal pause controls.
- Opt-in local Work Journal. Accessibility/focus context is the first signal;
  ScreenCaptureKit is a one-window, one-frame-per-second local fallback.
- Append-only JSONL journal metadata with bounded retention and local frame
  paths. Secure fields, excluded apps, target changes, TCC dialogs, missing
  Accessibility, and missing Screen Recording are represented as gaps.
- Dayflow remains a read-only source projection; it does not grant capture or
  action permission.
- Explicit Markdown memory snapshots through a security-scoped vault bookmark.
  No automatic writes, raw screenshots, window titles, credentials, or full
  transcripts are exported.
- Computer-use lifecycle events: request, preview, approve, start, complete,
  cancel, block, and fail. Prompt hashes and bounded summaries are recorded;
  raw prompts, screenshots, credentials, and window titles are not.
- One-shot computer-use approval is bound to the prompt and target bundle.
  Secure fields, excluded apps, target changes, prompt changes, and user Stop
  revoke the run.
- Permission doctor in onboarding and Settings. Accessibility and Screen
  Recording are independently checked and requested; computer use remains a
  separate per-run approval capability.
- Work Journal exposes a bounded session inspector and lets the user reveal a
  saved local frame in Finder without routing the frame through runtime or
  model APIs.

## User journey

1. Launch Conduit and configure an identity; review the permission doctor.
2. Create or resume an objective in Work. The presence dock starts quiet.
3. Enable Work Journal only when a local session log is wanted.
4. Chat and observe Thinking → Responding motion; Stop is always available.
5. Review action or computer-use approval in Actions before any external UI
   control occurs.
6. Pause/end capture or revoke computer use at any time; the timeline shows the
   resulting event or gap.
7. Save a sanitized objective/session snapshot to the selected vault only by
   pressing Save.

## Remaining alpha work

- Run the manual macOS TCC journey on a full Xcode/macOS environment.
- Verify ScreenCaptureKit behavior for Accessibility loss, secure fields,
  excluded apps, target changes, and privacy dialogs.
- Verify computer-use driver availability and all stop/revocation paths with a
  real Hermes/CUA installation.
- Run `swift test` under full Xcode; the current Command Line Tools setup cannot
  resolve XCTest.

## Safety boundary

Capture is observation, not action permission. Computer-use approval is
one-shot, target-bound, interruptible, and never inferred from Work Journal
consent. Memory export is explicit and local-only.
