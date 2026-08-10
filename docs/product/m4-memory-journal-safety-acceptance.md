# M4 continuity and safety acceptance

Use this checklist on a real macOS installation with full Xcode when validating
the native alpha. The current Command Line Tools environment can build the app
and run sidecar tests but cannot execute XCTest or complete interactive TCC
acceptance.

## Permission doctor

- [ ] Accessibility starts ungranted, can be requested/opened, and refreshes to
      Granted without changing Screen Recording status.
- [ ] Screen Recording remains optional until local Work Journal is enabled.
- [ ] Computer use explains that it is separately approved per run; no doctor
      state silently grants approval.

## Presence and Work Journal

- [ ] Dock is fixed at the bottom-left of the rail and is present after
      onboarding.
- [ ] Chat moves the mark through Thinking and Responding; Stop is visible while
      streaming and does not create duplicate cancellation events.
- [ ] Work Journal starts Off, requires an active session and an explicit click,
      and shows Capturing/Paused/Ended states.
- [ ] A denied or unavailable initial capture start leaves the journal in an
      explicit Unavailable state with a retry action; it never remains stuck in
      Preparing without a stream.
- [ ] Pause writes a visible gap; resume does not backfill the paused period.
- [ ] Secure fields, excluded apps, target changes, missing Accessibility,
      missing Screen Recording, and privacy dialogs produce gaps without raw
      values or window titles.
- [ ] Frames are window-scoped, local-only, bounded, and never sent to a model.
- [ ] Dayflow present, absent, and malformed responses produce safe events or a
      gap; card titles/summaries are not persisted as raw journal text.

## Computer use

- [ ] Request and preview appear before any run; approval is one-shot and bound
      to the prompt hash and target bundle.
- [ ] Requested/previewed approval can be cancelled; approved consent can be
      revoked; only a started run shows emergency Stop in the dock.
- [ ] Secure field, excluded app, target change, prompt change, missing
      permission, hard-blocked policy, user Stop, runtime failure, and session
      end leave bounded lifecycle events.
- [ ] Actions shows phase, safe summary, target, and restriction without raw
      prompt/screenshot/window-title content.

## Explicit memory

- [ ] Choose a directory vault, relaunch, and verify authorization reuse.
- [ ] Save twice explicitly and verify two distinct Markdown files under
      `Sources/Conduit/sessions/YYYY-MM-DD/`.
- [ ] Edit the first file manually, save again, and verify it is preserved.
- [ ] Verify no snapshot is written on launch, view appearance, pause/end,
      session completion, or quit.
- [ ] Verify stale, denied, unavailable, and existing-destination errors have
      safe recovery text and no partial files.
- [ ] Verify exported Markdown contains structured objective/session data only;
      no transcript, credentials, raw AX, screenshots, window titles, or bundle
      IDs.

## Verification limitations

- `swift build -c release` and sidecar unit tests are available locally.
- `swift test` requires full Xcode/XCTest.
- Native ScreenCaptureKit, TCC, driver, menu-bar light/dark, and relaunch
  behavior require manual macOS validation.
- QMD indexing/retrieval and automatic journal export remain out of scope.
