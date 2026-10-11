# Conduit — Product Specification and Project Delivery Plan

**Version:** 1.0  
**Date:** 2026-08-03  
**Status:** Proposed baseline for implementation  
**Product owner:** Harsha  
**Repository:** `harshabala/Conduit`  
**Primary platform:** macOS 14+  
**Primary knowledge system:** Existing Obsidian vault

---

## 1. Executive summary

Conduit is a persistent macOS work companion that helps a user carry an objective across applications, sessions, and models without repeatedly rebuilding context.

The product is not primarily a chat client, screen recorder, window manager, or computer-use demo. These are enabling capabilities. The core product is a **continuous work system** that:

1. understands the user's current objective and application context;
2. maintains a visible plan and work state;
3. chooses the appropriate model and tools without forcing the user to manage them;
4. prepares and executes actions with proportional approval;
5. preserves decisions, tasks, evidence, and outcomes in user-owned memory;
6. allows work to resume later without reconstructing the entire conversation.

### Product thesis

Current AI assistants are organised around isolated chats. Real work is organised around objectives, artefacts, decisions, people, applications, and deadlines. Conduit should therefore make the **work objective**, not the chat thread, the durable unit of interaction.

### Initial product wedge

The first credible version should solve one narrow but complete loop:

> While the user works across Mail, browser, Finder, and Office applications, Conduit understands the focused context, helps plan and draft the next action, asks for approval when necessary, performs a limited set of actions, and writes a usable work record to Obsidian.

### Recommended implementation strategy

- Native SwiftUI/AppKit application for the macOS shell and user experience.
- Hermes-compatible local sidecar for agent orchestration, providers, skills, and tools.
- Accessibility-first context sensing and interaction.
- Screenshot/vision only when semantic Accessibility context is insufficient.
- QMD-compatible retrieval over the existing Obsidian vault.
- Human approval based on action risk, not a blanket approval for every step.

---

## 2. Assessment of the existing planning draft

### 2.1 What is already strong

- Clear native macOS positioning.
- Correct decision to avoid rebuilding an entire agent runtime in Swift before validating the product.
- Strong Accessibility-first approach.
- Appropriate use of Obsidian as a user-owned system of record.
- Sensible separation between shell, harness, context, action, journal, and memory planes.
- Explicit recognition of TCC permissions, destructive-action approvals, and secure fields.
- Useful research on Hermes, Dayflow, QMD, and LLM-maintained wikis.

### 2.2 What needs to change

| Current weakness | Why it matters | Correction in this specification |
|---|---|---|
| Technology is described before the product contract | The implementation can become a collection of integrations without a coherent user outcome | Define objective, plan, work session, approval, artefact, memory, and outcome as first-class objects |
| The persistent rail is treated as the primary idea | A persistent pane is easy to copy and is not defensible by itself | Make continuity across work and time the core value; the rail is one surface |
| Computer use is over-emphasised | UI automation is fragile and can turn the product into a demo | Use native tools and semantic actions first; computer use is a fallback execution layer |
| Multi-model support is exposed as a feature | Users generally want the best result, not another model picker | Route models invisibly by task, cost, privacy, and capability; expose override only when useful |
| Roadmap is capability-based rather than outcome-based | Individual modules can be completed without producing a usable workflow | Organise milestones around end-to-end user journeys and measurable release gates |
| Memory is primarily described as storage paths | Durable memory requires write policies, provenance, confidence, lifecycle, and retrieval quality | Define memory types, write gates, merge rules, and retrieval evidence |
| No explicit domain model | Agents and engineers may implement incompatible interpretations of sessions, tasks, plans, and conversations | Provide canonical entities and state transitions |
| Acceptance criteria are mostly absent | An implementation agent cannot reliably determine whether work is complete | Add numbered requirements and testable acceptance criteria |

---

## 3. Product vision and principles

### 3.1 Vision

Conduit becomes the user's persistent work layer on macOS: it understands what the user is trying to accomplish, accompanies the user across applications, and compounds useful context over time while keeping the user in control.

### 3.2 Product principles

1. **Objectives over chats**  
   Chats are interaction records. Objectives are the durable unit of work.

2. **Planner before executor**  
   Before acting, Conduit should understand the desired outcome, constraints, evidence, and next step.

3. **Context should be earned, not assumed**  
   Every material claim about the user's work should be traceable to focused app context, a user instruction, a connected source, or durable memory.

4. **Invisible orchestration by default**  
   Model and tool routing should normally be automatic. The user should not need to understand provider capabilities to get work done.

5. **Computer use is a fallback**  
   Prefer APIs, file operations, Accessibility actions, and structured tools before pixel-based control.

6. **Approval should be proportional to risk**  
   Reading and drafting can be low-friction. Sending, deleting, publishing, purchasing, granting access, and irreversible changes require explicit approval.

7. **User-owned memory**  
   Durable knowledge should be human-readable, editable, exportable, and stored locally by default.

8. **No silent mutation of human work**  
   Conduit may propose, append, or create revisions. It must not silently overwrite important user-authored content.

9. **Graceful degradation**  
   If vision, computer use, a provider, or retrieval is unavailable, the product should fall back to a useful lower-capability mode.

10. **Trust is a product capability**  
    The interface must show what Conduit knows, what it plans, what it changed, and why approval is required.

---

## 4. Target user and jobs to be done

### 4.1 Primary user

A knowledge worker who spends most of the day across email, browser, messaging, documents, presentations, spreadsheets, file systems, meetings, and project notes.

The initial product is optimised for a single-user local installation rather than a multi-tenant enterprise deployment.

### 4.2 Core jobs

| Job | User need | Successful outcome |
|---|---|---|
| Resume work | “Remind me what I was doing and what remains.” | Conduit reconstructs the objective, latest artefacts, decisions, blockers, and next action |
| Understand current context | “Help with what is on screen without making me paste it.” | Conduit accurately identifies the application, relevant document or message, and selected content |
| Plan work | “Break this objective into practical steps.” | A visible, editable plan with dependencies and approval points |
| Produce an artefact | “Draft or modify the email, note, report, deck, or file.” | A usable artefact grounded in current context and prior decisions |
| Execute across apps | “Open, copy, organise, or update this across applications.” | The action is completed with evidence and appropriate approval |
| Preserve continuity | “Remember this decision and use it later.” | Durable, retrievable memory with provenance and confidence |
| Review the day | “What did I complete, decide, and leave open?” | A concise journal, task list, and work timeline |

---

## 5. Product model

### 5.1 Canonical entities

#### Objective
A durable outcome the user is trying to achieve.

Example: “Prepare the AFI document migration QC report for client review.”

Required fields:
- `objective_id`
- title
- desired outcome
- status
- created date and last active date
- related people
- related applications
- related artefacts
- active plan
- constraints
- success condition

Statuses:
- Draft
- Active
- Blocked
- Awaiting approval
- Completed
- Abandoned
- Archived

#### Work session
A bounded period in which the user and Conduit work on one primary objective.

Required fields:
- `session_id`
- objective reference
- start and end time
- application timeline
- user instructions
- plans and plan revisions
- actions attempted
- approvals
- artefacts created or modified
- decisions and tasks extracted
- outcome summary

#### Plan
A versioned set of steps for achieving an objective.

Each step has:
- step ID
- description
- status
- owner: user, Conduit, or external party
- dependencies
- required context
- expected output
- risk class
- approval requirement
- evidence of completion

#### Action
A concrete read or write operation performed through a tool, Accessibility, file operation, or computer use.

Action states:
- Proposed
- Awaiting approval
- Approved
- Executing
- Succeeded
- Failed
- Cancelled
- Rolled back

#### Artefact
A file, message, note, deck, spreadsheet, page, or structured output connected to an objective.

#### Memory item
A durable item that may be retrieved later.

Types:
- Decision
- Preference
- Fact
- Task
- Commitment
- Project context
- Person context
- Procedure
- Outcome

Every memory item must include provenance, timestamp, confidence, source objective, and write method.

#### Approval
A user decision permitting a proposed action or group of actions.

Approval must show:
- proposed effect
- target
- reversibility
- sensitive data involved
- grouped actions, if applicable
- expiry condition

### 5.2 Work graph

Conduit should represent work as a graph:

`Objective → Plan → Step → Action → Artefact → Decision/Task/Outcome`

Applications and conversations attach to this graph. They do not replace it.

This graph is the basis for:
- resuming work;
- explaining why an action was taken;
- retrieving related context;
- generating journals and status updates;
- measuring successful completion.

---

## 6. Interaction model

### 6.1 Primary surfaces

#### Menu bar
Used for:
- launch and hide;
- current status;
- pause sensing;
- quick capture;
- active objective;
- permission health.

#### Conduit rail
Persistent left-side work surface used for:
- active objective and plan;
- conversation;
- contextual suggestions;
- approval cards;
- activity timeline;
- model/tool status when expanded;
- session controls.

#### Work tile
The user's active application. Conduit may launch, activate, position, and interact with the application, but should not visually replace it.

#### Focus overlay
A temporary compact interface when full Work Mode is unnecessary. It can answer or capture without retiling the desktop.

### 6.2 Product modes

| Mode | Purpose | Context | Action capability |
|---|---|---|---|
| Quick Ask | One-off help | User-selected text and focused app | Read-only or draft only |
| Work Mode | Continuous objective-based work | Focused app, work graph, memory | Planning, drafting, approved actions |
| Review Mode | Reconstruct and summarise work | Session timeline, artefacts, decisions | Journal and task updates |
| Private Mode | Sensitive work | Minimal local context only | No screenshots; local model where configured |
| Paused | User wants no sensing | None | No actions or capture |

### 6.3 Core session flow

1. User starts or resumes an objective.
2. Conduit displays its understanding of the goal and current context.
3. Conduit proposes or updates a plan.
4. User edits, accepts, or bypasses the plan.
5. Conduit performs low-risk reads and prepares outputs.
6. Conduit requests approval at defined risk boundaries.
7. Conduit executes actions and records evidence.
8. Conduit updates plan state.
9. At session end, Conduit proposes decisions, tasks, and durable memory.
10. User accepts, edits, or rejects durable writes.

---

## 7. MVP scope

### 7.1 MVP promise

The MVP is successful when a user can start Conduit, resume or create an objective, receive useful assistance grounded in the currently focused application and Obsidian context, approve one limited cross-application action, and finish with a reliable work record.

### 7.2 Supported applications

Day-one application support should be intentionally narrow:

1. Apple Notes or TextEdit — safe automation test surface.
2. Finder — file selection, reveal, open, copy path.
3. Safari or Chrome — reading selected page context and opening URLs.
4. Outlook or Apple Mail — read selected email context and prepare a reply; sending remains approval-gated.
5. Microsoft Word or PowerPoint — identify active document and support limited text-based modifications where reliable.

Teams, Excel, Slack, complex web applications, and broad Office automation should follow after the core interaction loop is stable.

### 7.3 MVP functional boundary

Included:
- menu bar app and persistent rail;
- Work Mode tiling on one display;
- one active objective per session;
- visible editable plan;
- focused application detection;
- condensed Accessibility snapshot;
- optional screenshot on explicit request or fallback;
- two model/provider identities;
- automatic model routing with manual override;
- Hermes-compatible harness bridge;
- limited computer-use actions through a tested driver;
- risk-based approvals;
- Obsidian objective/session/journal writes;
- QMD-style retrieval from selected vault folders;
- pause sensing and Private Mode;
- action and approval audit log.

Excluded from MVP:
- unattended autonomous work;
- general-purpose background agents;
- full Dayflow-style continuous screenshot history;
- nightly autonomous wiki rewrites;
- multiple simultaneous objectives;
- team collaboration;
- mobile or Windows clients;
- marketplace for skills;
- voice-first interaction;
- full application coverage;
- replacing coding agents.

---

## 8. Functional requirements

### 8.1 Shell and session management

**FR-001 — Launch and availability**  
Conduit shall run as a menu bar application and optionally launch at login.

Acceptance criteria:
- app launches without opening a full traditional window;
- menu bar status reflects Ready, Working, Awaiting Approval, Paused, or Error;
- global hotkey opens the rail within one second under normal conditions.

**FR-002 — Work Mode**  
Conduit shall tile its rail and one target application on a selected display.

Acceptance criteria:
- default rail width is configurable between 25% and 40%;
- exiting Work Mode restores the prior application window frame when possible;
- the user can change the right-side application without closing the rail;
- failure to reposition a window does not terminate the session.

**FR-003 — Objective lifecycle**  
The user shall be able to create, resume, complete, abandon, and archive objectives.

Acceptance criteria:
- new sessions must be associated with an objective;
- recent objectives are visible from the rail;
- resuming an objective loads its latest plan, artefacts, decisions, and open tasks.

### 8.2 Context sensing

**FR-010 — Focused application detection**  
Conduit shall identify the focused application, window title, and available semantic elements.

Acceptance criteria:
- updates occur on focus change;
- app bundle ID and window title are retained in the session timeline;
- secure fields are detected and excluded from prompts and logs.

**FR-011 — Context minimisation**  
Conduit shall send only context reasonably required for the current request.

Acceptance criteria:
- full Accessibility trees are reduced before provider transmission;
- the rail can show a human-readable “Context being used” summary;
- the user can exclude an application from sensing.

**FR-012 — Screenshot fallback**  
Conduit may capture a screenshot only when requested, configured, or required because semantic context is insufficient.

Acceptance criteria:
- Screen Recording permission is not required for read-only AX mode;
- screenshot use is visible in the session timeline;
- screenshots are not persisted by default;
- configured sensitive applications are blocked from screenshot capture.

### 8.3 Planning and orchestration

**FR-020 — Plan generation**  
For multi-step work, Conduit shall create a visible plan before material execution.

Acceptance criteria:
- each step has an owner, state, output, and risk class;
- the user can edit, reorder, skip, or add steps;
- plan revisions are versioned;
- a simple one-step request may execute without a formal multi-step plan.

**FR-021 — Automatic model routing**  
Conduit shall select a model identity using task capability, privacy, latency, and cost policies.

Acceptance criteria:
- routing decision is logged;
- the user can pin a model for a session;
- unavailable providers trigger fallback or an actionable error;
- model routing never silently expands tool permissions.

**FR-022 — Tool selection**  
Conduit shall prefer structured tools and semantic actions over vision-based clicks.

Default priority:
1. connector or native API;
2. file-system operation;
3. application-specific automation;
4. Accessibility action;
5. screenshot-guided computer use.

### 8.4 Actions and approvals

**FR-030 — Action proposal**  
Before a risky action, Conduit shall display what will happen and to what target.

**FR-031 — Risk classification**

| Risk | Examples | Default behaviour |
|---|---|---|
| R0: Observe | Read window title, inspect AX tree | No approval |
| R1: Prepare | Draft text, create local preview | No approval; show result |
| R2: Reversible local change | Create file, move non-critical file, edit draft | Session or step approval |
| R3: External effect | Send email, post message, submit form, share file | Explicit immediate approval |
| R4: High impact | Delete data, purchase, payment, permissions, security settings | Block in MVP or require enhanced confirmation |

Acceptance criteria:
- every action has a risk class;
- approvals expire if target or effect changes;
- the user can approve one action or a clearly bounded action group;
- approval history is retained locally.

**FR-032 — Action evidence**  
Conduit shall record evidence of success or failure.

Evidence may include:
- resulting file path;
- updated document hash or modification time;
- application confirmation state;
- semantic element value after action;
- screenshot only when necessary and permitted.

### 8.5 Memory and continuity

**FR-040 — Retrieval**  
Conduit shall retrieve relevant items from configured Obsidian collections.

Acceptance criteria:
- results include file path and supporting excerpt;
- retrieved context is visible on request;
- low-confidence retrieval is labelled;
- the system does not claim a memory that cannot be traced to a source.

**FR-041 — Durable write proposal**  
At session end, Conduit shall propose decisions, tasks, outcomes, and notes for durable storage.

Acceptance criteria:
- durable writes are previewed;
- user-authored prose is not overwritten silently;
- accepted writes include source objective and session IDs;
- rejected writes are not repeatedly proposed without new evidence.

**FR-042 — Resume objective**  
When resuming an objective, Conduit shall show:
- objective summary;
- last completed step;
- open tasks and blockers;
- recent artefacts;
- material decisions;
- recommended next action.

### 8.6 Work journal

**FR-050 — Session timeline**  
Conduit shall maintain a lightweight timeline of meaningful application changes and actions.

MVP timeline events:
- session start/end;
- focused application change;
- objective change;
- plan change;
- tool invocation;
- approval;
- artefact creation/modification;
- memory write.

**FR-051 — Daily journal**  
Conduit shall produce a Markdown daily summary from completed sessions.

The journal should separate:
- completed work;
- decisions;
- open tasks;
- blockers;
- linked objectives and artefacts.

---

## 9. Non-functional requirements

### Privacy
- Local-first operation.
- No screen capture persistence by default.
- Clear per-application sensing exclusions.
- Provider transmission policy visible in settings.
- Secrets stored in Keychain.
- Sensitive AX roles and secure text fields excluded.

### Performance
- Rail opens in less than one second after hotkey activation.
- Focus changes reflected in the context indicator within two seconds.
- Streaming response begins within five seconds for a healthy configured provider.
- Background sensing should remain below an agreed CPU and battery threshold during idle work.

### Reliability
- Sidecar crash must not crash the native application.
- Failed actions must leave the plan in an explainable state.
- Obsidian writes use atomic file operations where possible.
- The application must recover incomplete sessions after restart.

### Accessibility
- Full keyboard operation for rail, plan, and approvals.
- VoiceOver labels for interactive controls.
- High-contrast and light/dark appearance support.

### Observability
Local diagnostic data should include:
- sidecar health;
- provider latency and errors;
- context sensor status;
- action attempts and results;
- memory retrieval latency;
- permission status.

No diagnostic log should contain raw passwords, secure fields, or unredacted sensitive screenshots.

---

## 10. Safety and trust architecture

### 10.1 Safety policy layers

1. **Capability policy** — what tools are available.
2. **Context policy** — what information may be read or sent.
3. **Action policy** — which operations are allowed.
4. **Approval policy** — which user confirmation is required.
5. **Audit policy** — what evidence is retained.
6. **Memory policy** — what may become durable knowledge.

### 10.2 Hard blocks for MVP

Conduit shall not autonomously:
- enter passwords or authentication codes;
- approve macOS permission prompts;
- perform payments or purchases;
- change system security controls;
- delete large or ambiguous sets of files;
- send messages without explicit approval;
- publish content publicly;
- grant application or file permissions;
- execute shell commands outside an allowlisted project workspace without confirmation.

### 10.3 Trust UI

The rail should make four states continuously understandable:

- **What I understand** — current objective and context.
- **What I am planning** — current step and next step.
- **What I am doing** — active tool/action and target.
- **What needs you** — approvals, ambiguity, or blocked dependencies.

---

## 11. Technical architecture

### 11.1 Recommended system boundary

#### Native macOS application
Owns:
- user interface;
- menu bar and rail;
- window tiling;
- TCC onboarding;
- focused application sensing;
- local policy enforcement;
- approval user experience;
- Keychain credentials;
- file-system security-scoped bookmarks;
- local session state;
- Obsidian write bridge.

#### Agent sidecar
Owns:
- model-provider abstraction;
- tool and skill execution;
- planning loop;
- model routing;
- computer-use integration;
- retrieval tool calls;
- streamed events;
- provider retries and rate-limit handling.

### 11.2 Required contracts

The Swift app and sidecar must communicate through a versioned local protocol. HTTP over localhost or JSON-RPC over stdio are acceptable for the first implementation. The protocol should not depend directly on Hermes internal Python classes.

Minimum event contract:

```json
{
  "protocol_version": "1.0",
  "event_id": "evt_...",
  "session_id": "ses_...",
  "objective_id": "obj_...",
  "type": "plan.updated",
  "timestamp": "2026-08-03T12:00:00Z",
  "payload": {}
}
```

Required commands:
- `runtime.health`
- `session.start`
- `session.resume`
- `session.end`
- `context.update`
- `message.send`
- `plan.update`
- `action.approve`
- `action.reject`
- `action.cancel`
- `memory.search`
- `memory.write`
- `provider.list`
- `provider.configure`

Required streamed events:
- `assistant.delta`
- `assistant.completed`
- `plan.proposed`
- `plan.updated`
- `action.proposed`
- `action.started`
- `action.completed`
- `action.failed`
- `approval.requested`
- `memory.retrieved`
- `memory.write_proposed`
- `runtime.error`

### 11.3 Local persistence

Recommended split:

| Data | Storage |
|---|---|
| Application settings | UserDefaults / GRDB |
| Objectives and sessions | GRDB |
| Provider credentials | Keychain |
| Heavy temporary captures | Application Support with retention policy |
| Durable user knowledge | Obsidian Markdown |
| Search index | QMD local index |
| Diagnostic logs | Rotating local logs |

### 11.4 Obsidian write model

Recommended namespaces:

```text
Sources/Conduit/sessions/
Work/Objectives/
Work/Journal/
Work/Tasks/
Work/Decisions/
```

Example objective frontmatter:

```yaml
---
source: conduit
objective_id: obj_123
status: active
created_at: 2026-08-03T12:00:00Z
updated_at: 2026-08-03T14:30:00Z
related_apps:
  - com.microsoft.Outlook
  - com.microsoft.Powerpoint
confidence: 1.0
---
```

Write rules:
- append or create by default;
- explicit merge for existing human-authored files;
- atomic writes;
- stable IDs in frontmatter;
- no binary media in the vault by default;
- every generated claim links back to a session or source.

---

## 12. Model and tool routing

### 12.1 Identity abstraction

An identity is a policy bundle, not merely a model name.

Example:

```yaml
name: Work Fast
provider: openrouter
model: selected-fast-model
tool_policy: standard
privacy_policy: cloud_allowed
cost_tier: low
latency_target: fast
```

Initial identities:
- **Work Fast** — short contextual questions, extraction, simple drafting.
- **Deep Work** — planning, complex synthesis, long documents.
- **Private Local** — sensitive summarisation and retrieval where local inference is available.

### 12.2 Routing dimensions

- capability required;
- tool support;
- context size;
- vision requirement;
- privacy policy;
- expected latency;
- cost ceiling;
- provider health;
- user-pinned preference.

### 12.3 Routing behaviour

The user should normally see a simple status such as “Using Deep Work for this plan.” Detailed provider/model information should be available through an expandable inspector, not dominate the main interface.

---

## 13. Project delivery model

### 13.1 Assumption

This plan assumes one product owner working with one or more coding agents, with periodic manual testing on the target Mac. Calendar duration depends on agent reliability and the amount of usable code in the existing repository.

### 13.2 Delivery rules

- Every milestone must end in a demonstrable user journey.
- No large-scale fork before a spike proves integration value.
- Build vertical slices before broad application support.
- Maintain a decision log for architecture and scope changes.
- Do not merge generated code without build, unit, and smoke-test evidence.
- Keep all sidecar interfaces behind Conduit-owned adapters.

---

## 14. Work breakdown structure

### Epic E0 — Repository and build recovery

Outcome: A clean, reproducible native build with an agreed architecture baseline.

Tasks:
- install and select full Xcode;
- inventory existing targets, missing files, dependencies, and tests;
- choose whether to repair the existing target or create `ConduitWorkMode`;
- establish build scripts and environment checks;
- add architecture decision records;
- create a minimal menu bar app and rail shell;
- establish CI for build and unit tests.

Exit criteria:
- clean clone can build with documented steps;
- app launches from Xcode;
- menu bar item and empty rail work;
- no missing source references;
- baseline tests pass.

### Epic E1 — Runtime bridge and provider identities

Outcome: The rail can hold a streamed conversation through a sidecar with two providers.

Tasks:
- spike Hermes installation and licensing obligations;
- define Conduit runtime protocol;
- create sidecar process manager;
- implement health checks and restart handling;
- stream assistant events to Swift;
- configure two provider identities;
- store secrets in Keychain;
- implement automatic fallback and model pinning.

Exit criteria:
- user can send a prompt and receive a streamed response;
- provider secrets never appear in logs;
- sidecar restart is recoverable;
- two identities pass smoke tests;
- runtime protocol is versioned and documented.

### Epic E2 — Objective, plan, and session core

Outcome: Conduit behaves as a work system rather than a chat shell.

Tasks:
- implement objective data model;
- implement session lifecycle;
- implement plan and step model;
- create objective selector and resume UI;
- show current and next plan steps;
- persist plan revisions;
- produce end-of-session outcome summary.

Exit criteria:
- user can create and resume an objective;
- plan survives application restart;
- session summary references completed and open steps;
- chat records are linked to, but do not define, the objective.

### Epic E3 — Work Mode and app context

Outcome: The rail remains persistent while the user switches among supported work applications.

Tasks:
- implement single-display tiling;
- preserve and restore window frames;
- detect focused application and window;
- implement condensed AX snapshots;
- add context inspector;
- add per-application sensing exclusions;
- detect secure fields;
- implement screenshot-on-demand fallback.

Exit criteria:
- Work Mode functions across at least three supported applications;
- focused context updates within two seconds;
- user can see what context is being used;
- secure fields are not captured;
- app exclusion is enforced.

### Epic E4 — Action plane and approvals

Outcome: Conduit safely performs a narrow set of useful actions.

Initial actions:
- open an application or file;
- reveal a file in Finder;
- copy selected content into a new note;
- prepare an email reply;
- insert text into a safe test application;
- open a browser URL.

Tasks:
- integrate Accessibility actions;
- spike and integrate `cua-driver` behind an adapter;
- implement action state machine;
- implement risk classifier;
- implement approval cards;
- implement cancellation and timeout;
- capture post-action evidence;
- build a local action audit screen.

Exit criteria:
- at least five actions complete reliably in test scenarios;
- R3 actions cannot execute without immediate approval;
- changed target invalidates approval;
- action result is evidenced and attached to the plan step;
- driver failure degrades to a clear manual instruction.

### Epic E5 — Obsidian memory and retrieval

Outcome: The user can ask what was decided previously and receive traceable evidence.

Tasks:
- configure vault access through a security-scoped bookmark;
- define Conduit namespaces;
- implement QMD adapter;
- implement retrieval result model;
- show source paths and excerpts;
- implement memory write proposal;
- implement append/create/merge policies;
- write objective and session summaries;
- implement “Remember this.”

Exit criteria:
- a prior decision can be retrieved from the vault;
- source excerpt and path are available;
- durable writes can be accepted, edited, or rejected;
- no human prose is overwritten without explicit merge;
- a resumed objective uses previous durable context.

### Epic E6 — Work journal and review

Outcome: Conduit provides a reliable record of the user's workday without requiring full-time screen recording.

Tasks:
- create meaningful event timeline;
- classify events into work blocks;
- generate daily Markdown journal;
- extract tasks and decisions;
- build Review Mode;
- allow correction before durable write;
- add retention controls for temporary captures.

Exit criteria:
- daily journal accurately lists completed work and open tasks for test sessions;
- user can remove or correct events;
- screenshots are absent unless explicitly enabled;
- journal links to objectives and artefacts.

### Epic E7 — Product hardening

Outcome: A trustworthy private beta suitable for daily personal use.

Tasks:
- first-run permission wizard;
- runtime and permission doctor;
- graceful offline mode;
- crash recovery;
- performance profiling;
- accessibility audit;
- privacy controls and data deletion;
- signed/notarised build strategy;
- installation and update mechanism;
- security review of sidecar and computer-use boundaries.

Exit criteria:
- five consecutive workdays without data loss;
- no critical safety defect in the release checklist;
- clean uninstall and local data deletion are documented;
- permission failures are diagnosable;
- beta build can be installed outside Xcode.

---

## 15. Milestone plan

### Milestone M0 — Feasibility proof

Goal: Prove the four highest-risk dependencies independently.

Spikes:
1. Hermes-compatible sidecar responds through a Conduit-owned protocol.
2. `cua-driver` or equivalent performs one safe AX action in Notes without corrupting user input.
3. QMD indexes and retrieves a known Obsidian note with evidence.
4. Swift app tiles itself beside another application and restores the layout.

Release gate:
- all four spikes work on the target Mac;
- each spike has recorded limitations;
- sidecar, driver, and QMD can be replaced through adapters;
- decision log freezes the MVP architecture.

### Milestone M1 — Conversational shell

User journey:
- launch Conduit;
- configure an identity;
- open rail;
- ask a question;
- receive a streamed answer;
- close and reopen without losing configuration.

Included epics: E0, part of E1.

### Milestone M2 — Objective-based Work Mode

User journey:
- create an objective;
- enter Work Mode;
- see focused application context;
- receive a plan;
- switch the work tile;
- resume the same objective later.

Included epics: E2, E3.

### Milestone M3 — Safe execution

User journey:
- ask Conduit to prepare a reply or create a note;
- review the proposed action;
- approve it;
- see the action complete with evidence;
- see the plan update.

Included epic: E4.

### Milestone M4 — Durable continuity

User journey:
- complete a work session;
- approve decisions and tasks for Obsidian;
- start a later session;
- ask what was decided;
- receive a sourced answer;
- continue from the correct next step.

Included epics: E5, E6.

### Milestone M5 — Private beta

User journey:
- install a signed build;
- complete onboarding;
- use Conduit for a normal workweek;
- diagnose failures;
- pause or delete sensing data;
- recover after restart or sidecar failure.

Included epic: E7.

---

## 16. Prioritised release backlog

### P0 — Required for first end-to-end MVP

- reproducible native build;
- rail and menu bar;
- runtime bridge;
- two provider identities;
- objective/session/plan model;
- Work Mode tiling;
- focused app and AX context;
- safe action framework;
- explicit approval for external effects;
- Obsidian retrieval and write proposals;
- session timeline and journal;
- pause and Private Mode;
- local audit log.

### P1 — Required for useful daily beta

- multi-display behaviour;
- improved Office application recipes;
- provider cost and latency reporting;
- plan templates;
- better action recovery;
- richer task extraction;
- session search;
- update mechanism;
- signed/notarised distribution.

### P2 — Post-validation expansion

- voice input;
- scheduled reviews and briefs;
- deeper Google and Microsoft APIs;
- multiple concurrent objectives;
- skill marketplace;
- team workspaces;
- mobile companion;
- cloud sync beyond user-owned storage;
- autonomous wiki maintenance.

---

## 17. Quality strategy

### 17.1 Test layers

| Layer | Tests |
|---|---|
| Unit | plan state, approval expiry, risk classification, memory merge, redaction |
| Contract | Swift-sidecar protocol, provider events, action events |
| Integration | Accessibility snapshots, QMD retrieval, Obsidian writes, Keychain |
| UI | objective creation, plan editing, approvals, pause controls |
| Scenario | complete user journeys across supported applications |
| Safety | secure fields, changed targets, destructive prompts, prompt injection in screen content |
| Recovery | sidecar crash, provider timeout, app restart, partial Obsidian write |

### 17.2 Golden scenarios

1. **Email reply**  
   Read selected email → retrieve project context → draft reply → request send approval → send or leave as draft → record outcome.

2. **Project resume**  
   Resume objective → retrieve prior decision and open task → open related file → propose next step.

3. **Meeting follow-up**  
   Capture notes → extract decisions and actions → create Obsidian session summary → prepare follow-up message.

4. **Document revision**  
   Read active document context → propose edits → apply reversible local edit → show diff or evidence → update plan.

5. **Privacy failure**  
   Enter secure field or excluded application → sensing pauses → no provider payload contains restricted content.

---

## 18. Success metrics and release gates

### Product metrics

| Metric | MVP target |
|---|---|
| Activation | User completes provider setup, permission setup, and first grounded session |
| Time to first grounded help | Under 60 seconds after onboarding |
| Context correctness | At least 85% on a curated supported-app test set |
| Plan usefulness | User accepts or lightly edits the initial plan in at least 70% of multi-step test sessions |
| Action success | At least 90% for allowlisted MVP actions in controlled scenarios |
| Resume accuracy | Correct objective, latest artefact, and next step in at least 90% of test sessions |
| Memory evidence rate | 100% of durable factual retrievals have a traceable source |
| Critical safety incidents | Zero |
| Five-day utility | Conduit is used on at least four of five workdays during private beta |

### Engineering release gate

A milestone is not complete until:
- defined user journey passes;
- required automated tests pass;
- known limitations are recorded;
- no open critical safety issue remains;
- telemetry or diagnostic evidence exists;
- documentation is updated.

---

## 19. Principal risks and decisions

| Risk | Severity | Decision or mitigation |
|---|---:|---|
| Product becomes a wrapper around unrelated open-source projects | High | Conduit owns product model, protocol, UI, policy, and memory contracts; dependencies sit behind adapters |
| Hermes fork creates maintenance burden | High | Start as sidecar dependency or shallow fork; fork only after protocol and required changes are proven |
| Computer-use reliability is insufficient | High | Narrow allowlisted actions; AX/API first; manual fallback; per-app recipes |
| Continuous sensing feels invasive | High | Event-based AX sensing, visible status, pause control, exclusions, no default screenshot history |
| Objective and memory model becomes overly complex | Medium | Begin with one active objective, one plan, and a small set of memory types |
| Obsidian writes create clutter or conflicts | High | Dedicated namespaces, previewed writes, stable IDs, atomic operations, merge policy |
| Model cost becomes unpredictable | Medium | Identity policies, cost ceilings, context minimisation, local/fast routing |
| macOS private APIs break | High | Treat private-SPI driver as replaceable; maintain AX-only reduced mode |
| Electron apps expose poor AX trees | Medium | app-specific recipes and screenshot fallback, but do not claim universal support |
| Agent-generated code degrades architecture | High | contract tests, ADRs, small pull requests, build evidence, no direct dependency leakage |

### Decisions to freeze for MVP

1. Objective is the primary unit of work.
2. One active objective per session.
3. Native macOS shell plus replaceable local sidecar.
4. Accessibility-first sensing and action.
5. Screenshot capture is fallback, not default history.
6. Computer use is bounded and approval-aware.
7. Obsidian is durable user-owned memory.
8. QMD is accessed through a Conduit adapter.
9. Two provider identities are enough for MVP.
10. Voice, teams, and unattended automation are out of scope.

---

## 20. Immediate execution plan

### Step 1 — Repository audit

Deliverables:
- `docs/audit/repository-audit.md`
- list of missing source files and broken references;
- target/dependency diagram;
- build blockers;
- recommendation: repair existing target or create a clean target.

### Step 2 — Architecture decision records

Create:
- `ADR-001-native-shell-sidecar.md`
- `ADR-002-objective-work-graph.md`
- `ADR-003-context-and-privacy.md`
- `ADR-004-action-risk-and-approval.md`
- `ADR-005-obsidian-memory.md`

### Step 3 — Four feasibility spikes

Each spike must produce:
- runnable code;
- command or UI steps;
- result evidence;
- limitations;
- keep/replace decision.

### Step 4 — Freeze protocol and domain model

Deliverables:
- `docs/contracts/runtime-protocol-v1.md`
- `docs/domain/objective-session-plan.md`
- JSON schemas for commands and events;
- contract tests.

### Step 5 — Build Milestone M1

Do not begin broad computer-use implementation before the shell, runtime bridge, and objective/session foundation are stable.

---

## 21. Instructions for an implementation agent

The implementation agent should follow these rules:

1. Read this specification, current repository documentation, and ADRs before modifying code.
2. Inspect the repository and report contradictions before assuming missing behaviour.
3. Work one epic or narrowly defined task at a time.
4. State the user journey and acceptance criteria being implemented.
5. Keep Hermes, QMD, and computer-use dependencies behind Conduit-owned interfaces.
6. Do not expose dependency-specific data structures to Swift UI modules.
7. Add tests for every state machine, policy, protocol, and persistence change.
8. Never weaken approval or privacy controls to make a demo pass.
9. Do not add providers, applications, or background features outside the current milestone.
10. After each task, provide:
   - files changed;
   - design decisions;
   - build/test evidence;
   - known limitations;
   - next recommended task.

### Definition of done for an agent task

A task is complete only when:
- code compiles;
- relevant tests pass;
- acceptance criteria are demonstrated;
- error states are handled;
- documentation is updated;
- no secrets or local machine paths are committed;
- changes remain within the stated scope.

---

## 22. Suggested repository structure

```text
Conduit/
  App/
    Shell/
    WorkMode/
    Objectives/
    Plans/
    Approvals/
    Settings/
  Core/
    Domain/
    Policies/
    Persistence/
    Diagnostics/
  Platform/
    Accessibility/
    ScreenCapture/
    WindowManagement/
    Keychain/
    FileAccess/
  Bridges/
    Runtime/
    ComputerUse/
    QMD/
    Obsidian/
  Sidecar/
    conduit_runtime/
    adapters/
    skills/
    tests/
  Tests/
    Unit/
    Contract/
    Integration/
    Scenarios/
  docs/
    adr/
    audit/
    contracts/
    domain/
    product/
    test-scenarios/
```

---

## 23. Product positioning

### One-line description

**Conduit is a persistent macOS work companion that carries an objective across applications, models, and sessions, safely executes the next step, and preserves the decisions and artefacts needed to continue later.**

### What makes it different

- Work is organised around objectives rather than chat threads.
- Context follows the user across applications.
- Model and tool selection are orchestrated rather than manually managed.
- Plans and approvals make execution understandable and controllable.
- Memory is user-owned and source-backed.
- The product can resume work, not merely recall conversation text.

### What Conduit is not

- a universal autonomous desktop agent;
- a screen-recording analytics product;
- a model comparison interface;
- an Obsidian replacement;
- a coding-agent replacement;
- a window tiler with chat attached.

---

## 24. Final recommendation

The project should proceed, but only after reducing the first release to one coherent vertical slice. The most important design choice is not Hermes versus Swift, Dayflow versus custom capture, or one model versus another. It is whether Conduit is built around a durable **objective and work graph**.

A technically impressive shell that can see and click across applications will remain a demo unless it can answer:

- What is the user trying to achieve?
- What has already been done?
- What evidence supports the current understanding?
- What is the next useful step?
- What can Conduit do safely without interrupting?
- What requires approval?
- What should be remembered so the work can continue later?

This specification makes those questions the centre of the product and converts the existing research plan into a milestone-driven implementation programme.
