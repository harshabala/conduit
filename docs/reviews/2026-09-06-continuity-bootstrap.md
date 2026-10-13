# Continuity startup safety

Date: 2026-09-06
Branch: `codex/fix-all-review-issues`
Baseline: `dd19635`, with pre-existing uncommitted cancellation and storage changes preserved.

## Scope

Fail closed while live continuity history loads or when initialization/bootstrap fails. Prevent legacy fallback writes, runtime/focus startup, and new engine/action execution. Preserve intentional legacy-only test injection. Show the actual history recovery reason rather than a misleading missing-key message.

No migration, automatic compaction, history deletion, or persisted-content redaction was performed in this task. No production app was packaged or launched. Changes remain uncommitted.

## Verification

- Actual app sources, excluding the app entry point, compiled with current ConduitCore into an isolated behavioral harness.
- Initial regression failed: initialization failure did not immediately block objective writes.
- Four scenarios passed after the fix: initialization failure, bootstrap failure, successful bootstrap, and legacy injection.
- Independent spec review found misleading Chat availability copy. New message assertions failed before the correction and passed afterward, including configured-provider and Hermes precedence.
- Parent reran the revised harness: four passes, exit 0.
- `git diff --check`: exit 0.
- Spec compliance review: approved after correction.
- Code-quality review: approved after strengthening the Hermes test with ready-state setup and an engine-factory spy. No remaining findings in the bounded review.
- Parent reran the final rebuilt harness after that test change: four passes, exit 0.
- Full XCTest: unavailable on this host (`no such module 'XCTest'`, Command Line Tools selected). Harness results are not a full XCTest pass.
- Live UI, packaged startup, full regression suite, signing, and release validation: not performed.

## Repeatable isolated verification

Run from the worktree using zsh. This compiles a test executable, not a production app bundle. Fixtures use temporary databases, isolated defaults, an inert execution engine, and a non-executable consent action.

```zsh
conduit_check_dir=$(mktemp -d /tmp/conduit-bootstrap-check.XXXXXX)
swiftc -emit-module -emit-library -module-name ConduitCore -parse-as-library \
  -module-cache-path "$conduit_check_dir/cache" Sources/ConduitCore/*.swift \
  -emit-module-path "$conduit_check_dir/ConduitCore.swiftmodule" \
  -o "$conduit_check_dir/libConduitCore.dylib"
swiftc -D CONTINUITY_HARNESS -parse-as-library -module-name Conduit \
  -I "$conduit_check_dir" -I Sources/CSQLite -L "$conduit_check_dir" \
  -lConduitCore -Xlinker -rpath -Xlinker "$conduit_check_dir" \
  -module-cache-path "$conduit_check_dir/cache" \
  $(rg --files Sources/Conduit -g '*.swift' -g '!main.swift') \
  Tests/ConduitTests/ContinuityBootstrapTests.swift \
  -o "$conduit_check_dir/bootstrap-tests"
"$conduit_check_dir/bootstrap-tests"
git diff --check
```

## Next reliability work

Independent read-only analysis confirmed a separate durability gap: persistence methods return success before queued writes commit, and action execution may proceed before the save finishes. This task does not fix it.

Required next steps:

1. Awaitable throwing persistence with FIFO ordering, a sticky write failure, and a throwing shutdown barrier.
2. Serialized candidate-state mutations: derive from the latest committed state, save, then publish on the main actor. Capture the active objective ID with its snapshot.
3. Commit approval and execution reservation before invoking an action. Commit result and plan evidence together before publishing completion; distinguish a completed external action from failure to save its result and prevent replay.
4. Deterministic tests for blocked/failed writes, overlapping mutations, approval failure, execution re-entry, terminal-save failure, and shutdown failure.

This is a bounded safety improvement, not production acceptance or completion of the continuity-engine plan.
