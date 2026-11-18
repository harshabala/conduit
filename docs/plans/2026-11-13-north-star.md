# Conduit: North Star and the road to 10/10

Written 2026-11-13 from a review of the code, `PRODUCT.md`, the October plan and a conversation
with the owner. This replaces `2026-10-19-path-to-10.md` as the thing to work from. That plan
scored engineering health (8/10). This one scores whether Conduit does its job.

Read "Rules for agents" first, then take the first workstream whose "Done when" is not yet true.

## Why Conduit exists (the owner's words, tidied)

The owner wants to hand a real goal to an assistant that sits beside the work and carries it
through: half the screen is the assistant, half is the work. It should read what is open in the
browser tabs, use the AI services the owner already pays for, do the legwork in the background,
and come back with finished pieces to approve.

The owner's test case, which had to be done by hand because Conduit could not do it:

> "Apply for product manager jobs and prepare me for interviews." Conduit already knows my base
> CV. It asks me a short questionnaire about what I want. In the background it finds current
> listings and keeps a spreadsheet of them, dropping any that have closed. It writes a CV variant
> per job and shows me the set. Applying is one click each. For an interview (for example Origin
> Medical) it gathers the material, tells me what to feed into NotebookLM, and I get an audio
> briefing to listen to on a walk, plus quizzes and flashcards.

## North Star

**Goals finished end to end per week, where the owner's only work was answering questions and
approving.**

Guard rail: zero actions taken outside what the owner approved.

## What 10/10 looks like: three scenarios

1. **Job search.** The test case above, start to finish, on real listings.
2. **Interview prep.** Given a company and role, Conduit produces a prep pack: company and role
   brief, likely questions with the owner's own stories mapped to them, flashcards, a quiz, and an
   audio briefing.
3. **Beside the work.** With the rail open at half width, the owner asks "what's in my open tabs
   about this role?" and Conduit answers from the actual tabs, with links back to each.

## Where Conduit is today (purpose score: 4/10)

True today:
- Menu bar app with a floating rail: Work (objectives and plan steps), Chat, Actions, Settings.
- A local Python sidecar on loopback behind a per-launch token; keys in the Keychain.
- Five allowlisted actions under a risk-tiered approval policy with an audit trail: open an app
  or URL, copy, insert text into Notes or TextEdit, prepare an email.
- An "Advanced" tab that can drive a local Hermes agent, a computer-use driver and Dayflow.
- 39 Swift tests and 33 sidecar tests, all on logic. Accessibility helpers and a focus sensor exist.

Missing:
- **No goal engine.** An objective is a note with steps. Nothing plans, runs steps in the
  background, tracks state across days, or resumes.
- **No memory of the owner.** There is no profile, no base CV, no stored preferences.
- **No tab reading.** Nothing reads browser tabs into context.
- **No artefacts.** It cannot produce a spreadsheet, a document set or study material.
- **Computer use is a side tab**, not the way work gets done.
- **Never verified on screen.** No audit so far has looked at the running app; live streamed chat
  with real keys is untested.
- 22 uncommitted files sit in the original checkout and several branches are unmerged.

## Workstreams, in order

### 0. One clean base
- Merge `harsha/path-to-10`; resolve the 22 uncommitted files and the unmerged branches listed in
  `docs/PRODUCTION_READINESS.md` with the owner.
- **Done when:** one checkout, `./scripts/verify.sh` green, GitHub equals local.

### 1. Prove the basics on screen
- Launch the packaged app with a real key. Verify streamed chat with Stop, the rail at half-screen
  width, and every tab, with screenshots.
- **Done when:** a recorded run of onboarding through a streamed answer exists and the owner has
  seen it.

### 2. Owner profile and files
- A local profile: base CV, target roles, locations, salary floor, constraints, writing samples.
- A per-goal workspace folder where Conduit keeps what it makes. Everything is plain files the
  owner can open.
- **Done when:** the profile is filled by a short questionnaire and survives restart.
- 2026-11-16: built. `ConduitCore` holds `OwnerProfile`, `ProfileStore` (plain files `Profile/profile.json`, `base-cv.txt`, `writing-samples/sample-NN.txt`, private 0600/0700, atomic writes, unreadable files set aside as `.corrupt-<time>`), `ProfileQuestionnaire` and `GoalWorkspace` (`Goals/<id>/files/`, id and path escape checks). Settings has a "Your profile" questionnaire. Verified by 13 Swift tests (load, save, corrupt file, non-UTF-8 CV, restart through a fresh store, workspace path safety) via `./scripts/verify.sh`. The questionnaire UI compiles but was not looked at on screen (no screen grant in the agent shell); the owner should open Settings and fill it once.

### 3. Goal engine
- A goal becomes a plan of steps with states (waiting, running, needs the owner, done, failed),
  run in the background by the sidecar, resumable after quit, with one inbox of things that need
  the owner.
- Each step declares what it reads, what it writes and its risk tier before it runs.
- **Done when:** a three-step goal survives an app restart mid-run and finishes.
- 2026-11-16: built. Sidecar `goals.py`: plan of steps (states waiting, running, needs_owner, done, failed), each declaring reads, writes and risk before it can be planned; a step can touch only its declared paths. R0/R1 run alone; R2/R3 park as `needs_owner` and run only after `resolve` carries the id of an action the app approved in its own `ActionPolicy` and audit log plus the step fingerprint; R4 is blocked. State is plain files (`Goals/<id>/goal.json`, `events.jsonl`, `files/`), saved atomically; a state-dir lock stops two engines running one folder. Routes `/v1/goals`, `/v1/goals/inbox`, `/v1/goals/<id>/steps/<sid>/resolve` sit behind the existing token. The app polls the inbox, turns approval items into `goalStep` actions (never executed by `ActionExecutor`) and shows questions under Actions. Verified by `./scripts/verify.sh`: `test_goals.py` includes a goal whose worker process is SIGKILLed mid-step, restarted, and finishes (finished steps not redone, interrupted step retried, an interrupted approval-tier step asks again). Only harmless `demo.*` step kinds exist; nothing plans real goals yet and the UI was not looked at on screen. Limits: one worker runs steps one at a time; no cancel; goals are created by API only.

### 4. Read the work
- Read the open tabs of the owner's browser (title, URL, visible text) with consent per browser,
  and a per-site exclusion list. Start with the mechanism that needs the least permission; check
  what each browser actually allows before designing.
- **Done when:** scenario 3 passes.
- 2026-11-17 (coordinator decisions: goals resume on the next launch, no background service outliving the app; risk-gate parity test added against `docs/contracts/risk-gate.json`): sensor built behind a `BrowserTabSource` protocol with consent, exclusions and private-window rules; findings in `docs/browser-tab-reading.md`. Verified with a fake source (13 core tests + 5 app tests). The real AppleScript source was never run; scenario 3 is NOT claimed (no chat grounding from tabs yet, no recorded run).
- 2026-11-18: Chat grounding from a snapshot only, not a scoring point. A question about open tabs is answered from the last consented snapshot (`TabGrounding`), each line citing that tab's URL, including front-tab text when it was read. Excluded and unread tabs are not mentioned. A reply that cites a URL that was not read is replaced by a refusal and is not shown. No model is called and the browser is not launched. Verified by `TabGroundingTests` (3). Scenario 3 is still not claimed: no recorded run, and the real AppleScript source has never been run.

### 5. Research and artefacts
- A research step that uses the owner's chosen provider to find and verify items, and writes a
  spreadsheet with a source link and a last-checked date per row.
- A re-check step that marks rows whose link is dead or whose listing has closed.
- **Check first, do not assume:** what the owner's Grok subscription allows programmatically, and
  whether NotebookLM can be driven other than through its web page. Record the findings in
  `docs/`. If a service has no programmatic route, drive it through the browser with the owner
  watching, or use a different route to the same result (for audio, any text-to-speech the owner
  already has).
- **Done when:** a listings spreadsheet of at least 20 real, open roles exists, and a re-run a day
  later removes closed ones.
- 2026-11-17: step kinds `research.listings`, `research.recheck`, `artefact.spreadsheet` (real .xlsx via stdlib, or .csv) added behind a `ListingProvider` interface; only a fake adapter with 28 fixture rows ships. `research.recheck` is always R3; `research.listings` is R3 when the adapter reports `network`. Verified offline (13 tests in `test_goal_steps.py`; xlsx reopened with zipfile and parsed as XML, but never opened in Excel or Numbers). NOT done: no real provider, so no real listings; the "at least 20 real, open roles" and "re-run removes closed ones" criteria are not met (recheck marks rows closed/dead and keeps them). What the owner must check first: `docs/provider-notes.md`.

### 6. Job search, end to end (scenario 1)
- CV variants per listing, each with a short note on what changed and why, never inventing
  experience.
- "One click" means one approval per application. Conduit fills the form and stops at the final
  submit; the owner presses it or approves it. No application is ever sent unapproved.
- **Done when:** the owner completes three real applications this way.
- 2026-11-17: only the provider-free part: `cv.variants` (deterministic; reorders and emphasises existing CV lines, reports keywords present/missing, diff-style proposal and a note, and an unsupported-claims check that refuses any line not in the base CV). Applying is not built. LLM-written variants come later behind the provider adapter.
- 2026-11-17: "Find PM roles (demo data)" button on the Work tab creates the goal from template `find_roles` (questions for what the profile lacks, then research, spreadsheet, CV variants, inbox item "Review 20 listings and 20 CV variants"). Verified end to end in tests on the fake provider, over the real HTTP routes and the engine (files: `listings.json`, `listings.xlsx`, `cv/*`). The button and the card were not looked at on screen. Coordinator decision: goals resume on the next launch; no background service outlives the app.

### 7. Interview prep (scenario 2)
- Prep pack generator: briefs, question bank mapped to the owner's stories, flashcards, quiz,
  audio.
- **Done when:** the owner uses a pack for a real interview and says it replaced the manual work.

### 8. Feel
- Half-screen layout as a first-class mode. Motion, empty and loading states per `DESIGN.md`.
  The inbox of approvals is always one keystroke away.
- **Done when:** the owner accepts a screen recording of scenario 1.

## Rules for agents

- The approval policy and audit trail are not to be weakened. New capabilities get a risk tier.
- Sending, submitting, applying, paying or posting always needs the owner's approval of that
  specific item. Never enter passwords; sign-in is the owner's.
- Never invent experience, qualifications or facts in a CV or application.
- Never claim a provider capability you have not confirmed. Write down what you checked.
- `./scripts/verify.sh` green before every commit; GitHub Actions cannot run on this account.
- A scenario is claimed only with a recorded run.

## Needs the owner

- Base CV and answers to the profile questionnaire.
- Provider keys and sign-ins; the choice of which provider does research.
- Developer ID signing and notarization; the sandbox and bundling decisions from the October plan.
- Reviewing every recorded run.

## Scoring

One point each, ten in all: basics proven on screen (1); profile (1); goal engine survives
restart (1); tab reading (1); listings spreadsheet with re-check (1); three real applications (2);
prep pack used for a real interview (1); zero unapproved actions (1); owner accepts the feel (1).

Today: 4 on groundwork (rail, sidecar, approval policy, audit trail), 0 on finished goals.
