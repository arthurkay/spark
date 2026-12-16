# AGENTS.md

Guidance for AI coding agents working in this repository.

## Project

**Spark** — a Flutter app (Android/iOS/Linuc/MacOS/Windows) that acts as a remote client for a
running `opencode serve` HTTP server. The app's UI branding refers to the backend
as **SparkCode** (e.g. placeholders, headers, notifications). Under the hood it is
still the opencode server API. Spark lets users browse sessions, chat with the AI
(with live streaming), approve permission requests, pick models/agents, and browse
project files and diffs.

- App display name: **Spark** (`android:label`, `ShadcnApp.title`).
- UI library: **shadcn_flutter** (New York theme, zinc `#18181b` bg, cyan `#38bdf8`
  accent, no Material/Cupertino).
- State management: **flutter_riverpod**.
- Networking: **dio** (REST) + manual SSE parsing for the `/event` stream.
- Routing: **go_router**.
- Serialization: hand-written `fromJson`/`toJson` on model classes (build_runner
  is incompatible with the installed Dart 3.10 toolchain, so no codegen).
- Storage: **flutter_secure_storage** (server password) + **shared_preferences**
  (host/port, workspace selection, theme, collapse preference). The offline
  cache (`CacheService`) is scoped per server (`cache/servers/<serverId>/`):
  `ServerManagerController` sets the scope when the active server changes and
  deletes it when a server is removed or disconnected.
- Branding note: the opencode server API username (`opencode`) and the internal
  Dart identifiers (`opencodeClientProvider`, `OpencodeClient`, SharedPreferences
  keys `opencode_*`) are **real server API values** and must NOT be renamed to
  `spark`/`sparkcode` — doing so breaks auth and persistence. Only user-facing
  strings should say "SparkCode".

## Commands

```bash
# Install dependencies
flutter pub get

# Static analysis (ALWAYS run before considering a task done)
flutter analyze

# Format code (ALWAYS run before considering a task done). Use the Flutter
# SDK's dart (Dart >= 3.10): an older system `dart` cannot parse the
# null-aware map elements (`'key': ?value`) this code uses.
dart format .

# Run tests
flutter test

# Run the app (needs a device/emulator)
flutter run

# Judge animation smoothness / frame rate (see Performance below)
flutter run --profile
```

## opencode server API (v2 only)

The app targets the **opencode v2** server API (verified against 2.5.1) and does
not support v1 servers: `OpencodeClient.info()` throws
`UnsupportedServerException` when `/api/info` is missing (v1 answers its old
routes with the web UI's HTML) or reports a major version below
`minimumServerMajor`. The full spec is served at `GET /openapi.json` (behind auth).

```bash
opencode serve --port 4096                      # prints a generated password
OPENCODE_SERVER_PASSWORD=secret opencode serve --port 4096
```

Auth: HTTP Basic, username `opencode`. v2 **always** requires a password — the
server generates one at startup unless `OPENCODE_SERVER_PASSWORD` is set. The
in-app local server (`local_server_provider.dart`) generates its own per launch
and passes it via that env var.

Conventions that apply everywhere:

- Every route lives under `/api/…`.
- Responses are wrapped: `{ data: … }` (lists may add `cursor`). Exceptions:
  `GET /api/project` returns a bare array. `OpencodeClient` unwraps via
  `_data` / `_dataList` / `_dataMap`.
- A project is addressed by the deepObject query param
  `location[directory]=<abs dir>` (`OpencodeClient.location(dir)`). **Forms,
  permissions, files, VCS and PTY are location-scoped** — an unscoped
  `GET /api/form` returns nothing even when the project has a pending form, so
  listeners poll unscoped *and* once per known project.

Endpoints used (paths in `lib/core/api/endpoints.dart`):

- `GET /api/info` — `{version, …}`; connection check.
- `GET /api/event` — SSE stream (see below).
- Sessions: `GET /api/session?limit&order&archived&directory&project&cursor`
  (spans **all** projects; `listSessions` follows `cursor.next` up to
  `maxTotal` — a follow-up page sends only `cursor` + `limit`, the cursor encodes
  the filters), `POST /api/session` `{title, location:{directory}}`,
  `PATCH /api/session/:id` `{title?, archived?}` (204), `DELETE`,
  `GET /api/session/active` → `{data:{ses_…:{type:"running"}}}`.
  `Session` has `projectID` and `location.directory`; the list groups sessions
  by `projectID`, falling back to a path match.
- Messages: `GET /api/session/:id/message?limit&order&cursor&type`. Default
  order is newest first; with `order=desc`, `cursor.next` pages to **older**
  items. Never combine `cursor` with `order`. Items are typed: `user`
  (`text`, `files[]`), `assistant` (`content[]` blocks: `text` / `reasoning` /
  `tool`; `finish`; `error{type,message,status}`), `shell`, `idle`
  (`outcome` succeeded|failed|interrupted), plus `synthetic`, `system`,
  `skill`, `compaction`, `*-switched`. `MessageWithParts.fromV2`
  (`lib/core/models/message.dart`) maps them into the app's message/part shape.
- Turn control: `POST /api/session/:id/prompt` `{id, text, files[]}` — **no
  model/agent field**. `id` is a client-made message id (`newMessageId`,
  `lib/core/models/message_id.dart`) that makes a retry idempotent: the offline
  queue keeps one per queued message, so a resend never duplicates it. Files
  are `{uri: "data:<mime>;base64,…", name}` (`promptFile`); set those first with `POST …/model` `{model:{id,providerID}}`
  and `POST …/agent` `{agent}` (`ChatController._applySessionSettings` does so
  only when they differ from the transcript's last). `POST …/interrupt` stops a
  turn. `POST …/compact` `{}`.
- Undo/redo and fork: `POST …/revert/stage` `{messageID, files: true}` hides
  that message onward and restores files (`session.revert.messageID`);
  `DELETE …/revert` redoes; `POST …/revert/commit` deletes for good, as does the
  next prompt. `visibleMessageIdsProvider` stops at
  `ChatState.revertMessageId` (`messagesBeforeRevert`), and `UndoBanner`
  (`lib/features/chat/turn_actions.dart`) offers Redo/Discard.
  `POST …/fork` `{before?}` copies a session; "Fork from here" puts the
  message into the new session's draft (`chatDraftKey`).
- Rabbit-hole mode is a session instruction entry:
  `PUT/DELETE /api/experimental/session/:id/instructions/entries/spark-rabbit-hole`
  `{value}`.
- Models/agents: `GET /api/provider` (names), `GET /api/model?types=chat`
  (`enabled` models), `GET /api/model/default`, `GET /api/agent`
  (`{id, mode, hidden}` — `id` is the agent name). There is no default agent in
  config; `defaultAgentProvider` prefers `build`.
- Files: `GET /api/fs/list?path=` (`{path (relative, directories end in "/"),
  type}`), `GET /api/fs/read/<path>` (raw bytes → `FileContent.fromBytes`),
  `POST /api/experimental/fs/write?path=` (octet-stream body). mkdir/rm/mv run
  as one-off commands through `/api/shell` (`OpencodeClient.exec`: start, poll
  status, read output, delete), with `PtyShellRunner` as the fallback for
  servers without it.
- VCS/projects: `GET /api/vcs` → `{branch:{current,default}}`,
  `POST /api/vcs/init`, `GET /api/project`, `PATCH /api/project/:id` `{name}`,
  `GET /api/location` (current project).
- Diff: `GET /api/session/:id/diff?from&to` — `from`/`to` are **user message
  ids**; the whole-session diff is first → newest user message.
- Text generation without a session: `POST /api/experimental/generate/text`
  `{prompt, model}` → `{data:{text}}` (used by TTS preprocessing).
- PTY: `/api/pty`, `/api/pty/:id` (GET/PUT `{size}`/DELETE). The WebSocket
  cannot carry Basic auth: get a single-use ticket from
  `POST /api/pty/:id/connect-token` (header `x-opencode-ticket: 1`, ~60s) and
  connect to `ws://…/api/pty/:id/connect?cursor=0&ticket=…&location[directory]=…`.
  `ptyWebSocketUri` (`lib/core/api/pty_ws.dart`) does this; call it again for
  **every** (re)connect.
- Session terminals (persistent): a chat's terminal comes from
  `/api/experimental/session/:id/terminal` (list/create) and
  `/api/experimental/persistent-pty/:id` (resize/remove/connect-token/connect),
  so the phone and desktop share one shell that survives reconnects and the
  app closing. `PtyController` reuses a running one, falls back to `/api/pty`
  on 404/501, and connects with `takeover=true` (one controller at a time; a
  second attach without it is closed with 4404). Text frames are JSON control
  messages, never output; it resumes from `replay_complete.endOffset` and,
  after another client takes control, takes it back on the next keystroke.
  Disposing only detaches; the trash button removes the shell.

### SSE events (`GET /api/event`)

Lines are `data: {id, created, type, location, data:{…}, durable}` with
`: heartbeat` comments; `OpencodeEvent.properties` is `data`. The decoder is a
streaming `Utf8Decoder` so multi-byte characters split across chunks survive.
v2 emits **no `session.status`** — turn state comes from:

- `session.execution.started` / `.succeeded` / `.failed{error}` /
  `.interrupted` — authoritative running state (also `GET /api/session/active`
  on connect/reconnect).
- `session.step.started{assistantMessageID, agent, model}` (creates the
  assistant message), `.first-token`, `.streamed`, `.ended{finish}`, `.failed`.
- `session.text|reasoning.started{assistantMessageID, ordinal}`, `.delta{ordinal,
  delta}`, `.ended{ordinal, text}`. **`ordinal` counts per block type** (text
  after reasoning is text ordinal 0), so `v2BlockId(msgId, kind, ordinal)` matches
  the ids `fromV2` derives from a reloaded message. Blocks may overlap (text can
  start before reasoning ends).
- `session.tool.input.started/delta/ended`, `.called{input}`, `.progress`,
  `.success{content}`, `.failed{error}` — merged into a tool part via
  `v2ToolPartJson`.
- `session.retry.scheduled`, `session.inbox.*`, `session.model|agent.selected`,
  `session.compaction.*`, `session.usage.updated`,
  `session.created|deleted|renamed|archived|unarchived|moved`.
- `permission.asked{id, sessionID, action, resources, save, source}`,
  `permission.replied{sessionID, requestID, reply}`.
- `form.created{form}`, `form.replied{id}`, `form.cancelled{id}`.
- `server.connected`; the client synthesizes `server.reconnected`.

Tool names changed in v2: `shell` (input `{command}`) and `subagent` are shown
under their v1 names `bash` / `task` (`v2ToolName`); `write` takes
`{path, content}`.

### Permissions

Auto-allow is **per session** (`autoApproveSessionsProvider`, toggled from
the chat's session options or its header). Pending requests are never
auto-rejected for age.

`GET /api/permission/request` (location-scoped) lists pending requests; reply
with `POST /api/session/:id/permission/:requestID/reply`
`{decision: once|always|reject, message?}`. Modelled as `PermissionRequest`
(`lib/core/models/permission.dart`).

### Forms (questions are forms)

v2 replaced the question API with generic **forms**. The agent's `question` tool
creates a form with `metadata: {kind: "question", tool: {messageID, id}}` and one
field per question (`type: string` with `options`, `custom` for free text;
`multiselect` for multi-answer). Other forms can use every field type: `string`
(`format`, `pattern`, length), `number`, `integer` (bounds), `boolean`,
`multiselect` (item counts), and `external` (a URL completed elsewhere), with
`hidden` and `when: [{key, op: eq|neq, value}]` conditions.

- List: `GET /api/form` (location-scoped) or `GET /api/session/:id/form`.
- Reply: `POST /api/session/:id/form/:formID/reply` `{answer: {key: value}}`
  (204). Cancel: `DELETE /api/session/:id/form/:formID`.

Model: `FormRequest` / `FormFieldSpec` (`lib/core/models/form.dart`), with
`validateFormValue` and `buildFormAnswer` (only visible, answered fields). The
server rejects a reply until every visible `external` field is acknowledged
with `true` ("External form field must be acknowledged"); the sheet sets it
when the user taps **Open**. `FormListenerController`
(`lib/core/api/form_provider.dart`) keeps `pendingFormsProvider` current from
`form.*` events plus an 8s poll. UI: `FormSheetBody` / `openFormSheet` /
`FormBanner` (`lib/features/forms/form_sheet.dart`). A question tool chip opens
the pending form matching its call (`formForTool`, exact `callID` first), or a
read-only summary once it has been answered.

## Performance

**Never judge animation smoothness in a debug build.** `flutter run` (debug) runs
Dart in JIT with assertions on and pays shader-compilation cost on first use —
animations are visibly janky there regardless of the code. Use
`flutter run --profile` on a **physical device** and DevTools → Performance.

Rules the chat screen depends on — breaking these reintroduces streaming jank:

- **Never watch the whole `ChatController` from a widget that builds messages.**
  `ChatScreen` watches only `chatChromeOf` (coarse flags) and
  `visibleMessageIdsProvider` (transcript shape). Each bubble subscribes to its
  own message via `chatMessageProvider`, so a streamed token rebuilds one bubble
  instead of the screen, every visible bubble, and the composer's `TextField`.
  `MessageWithParts` has no `==` on purpose — identity equality is what makes
  that per-message subscription exact.
- **Value objects used in provider return types need `==`** (see
  `ModelSelection`). Without it a derived provider looks changed on every notify
  and the invalidation fans out.
- **Do not animate the chat scroll during streaming.** `_pinToBottom(animate:
  false)` uses `jumpTo`; an `animateTo` restarted on every delta never completes
  and the position never settles. `animate: true` is only for discrete events.
- **Keep side effects out of `build`.** Scroll and animation control live in
  `ref.listen`/`listenManual` callbacks.
- **Nothing expensive per build.** Syntax highlighting is cached *with the font
  already applied* (`_cachedHighlight`); `highlightAuto` is never called (it
  tries ~190 grammars synchronously); markdown parse/render results are cached;
  `base64Decode` for inline images goes through `DataUriCache` so `Image.memory`
  gets a stable byte-list reference and the image cache actually hits; images
  pass `cacheWidth`.
- **Bound worst cases rather than assuming inputs are small.** `unifiedEditDiff`
  trims the common prefix/suffix, then falls back to a block-replacement view
  above `_maxDiffCells`. Tool payloads over `_autoExpandLimit` start collapsed,
  and `_codeBlock` clips the *string* (`_clipToLines`) — constraining only the
  painted height still lays out the whole text.
- **Terminal output is coalesced** to one `terminal.write` per ~16ms frame, with
  partial UTF-8 sequences held across frames (`splitTrailingIncompleteUtf8`).

Motion values come from `lib/app/motion.dart` (`Motion.fast/base/slow/...`) —
don't inline `Duration`/`Curves` literals. Haptics go through
`lib/shared/haptics.dart`; `shadcn`'s `enableFeedback` is the click-sound path and
does not vibrate.

Pushed routes use `_stackPage` (`lib/app/router.dart`): a `CustomTransitionPage`
with a quick slide-and-fade from the right, timed by `Motion`. Use `context.push`
— do not hand-roll `Navigator.push(MaterialPageRoute(...))`, it won't match.

## Conventions

- Do NOT add code comments unless explicitly requested.
- **Do NOT commit or push code unless explicitly asked to.** The user must
  explicitly request a commit (e.g. "commit this", "push", "commit and push").
  Never auto-commit after making changes — always wait for the user's go-ahead.
- Inputs with a leading icon use `LeadingIconInput`
  (`lib/shared/widgets/leading_icon_input.dart`), not `InputFeature.leading`:
  shadcn's `TextField` paints text unclipped, so long text slides over the
  icon.
- Prefer shadcn_flutter widgets (`ShadcnApp`, `Button`, `Card`, `Input`,
  `TextArea`, `Select`, `Sheet`, `Badge`, etc.). Do not import `package:flutter/material.dart`
  for UI unless a specific primitive is unavailable.
- Feature-first folder layout under `lib/features/<feature>/`; shared code under
  `lib/core/` and `lib/shared/`.
- Riverpod providers live next to the feature they serve.
- Models use hand-written `fromJson`/`toJson`; there is no code generation.
- Chat text is rendered with `lib/shared/widgets/markdown_view.dart` (pure-Dart
  `markdown` package → AST → shadcn/flutter widgets). Fenced code blocks and
  inline `code` are routed to `CodeHighlightView` (`re_highlight`). Markdown
  parse results are cached by source string in a module-level map. Do NOT import
  `package:flutter/material.dart` inside `markdown_view.dart` (it conflicts with
  shadcn's `Column`/`Row`/`Table`); it intentionally imports only
  `package:flutter/widgets.dart`.
- Tool-call chips in `lib/features/chat/message_bubble.dart`: `_expandableToolTypes`
  lists tools whose content expands inline (`glob`, `read`, `edit`, `todowrite`,
  `write`, `bash`, `grep`). Such chips auto-expand only when their output is under
  `_autoExpandLimit`; larger payloads start collapsed so opening a session doesn't
  lay out megabytes of tool output. `_buildContentPreview` renders a structured
  widget per tool — `todowrite` parses its JSON payload into a checkbox/todo list
  (`_TodoRow` + `_TodoPriorityBadge`); `grep` shows Pattern/Path/Results; `bash`
  shows Command + Output. Content blocks use `ConstrainedBox` + `SingleChildScrollView`
  so short content (e.g. a single command or filename) stays minimal height while
  long output scrolls within a cap. Do NOT give `_codeBlock`/`_diffBlock` a fixed
  height or rely on `SelectableText.maxLines` for sizing (reserves full height) —
  `_codeBlock` instead clips the source string via `_clipToLines`, since a height
  constraint alone still pays full text layout.
- **edit tool chips** render a single interleaved unified diff (green `+` / red `-`
  lines via `CodeHighlightView(language: 'diff')`) under a "Diff" label, instead of
  two separate Removed/Added blocks. The diff is computed by `unifiedEditDiff()`
  (in `message_bubble.dart`; `@visibleForTesting`, covered by
  `test/edit_diff_test.dart`) from the tool's `oldString`/`newString`. It trims the
  common prefix/suffix before running LCS on the remainder, and degrades to a
  block-replacement view past `_maxDiffCells`. When only one side exists it falls
  back to the single colored block.
- **App + notification icons** are generated, not codegen'd. Run
  `python3 tools/generate_icons.py` (Pillow only) to (re)write
  `android/app/src/main/res/mipmap-*/ic_launcher.png` (color launcher, zinc rounded
  square + cyan sparkle — matches the `LucideIcons.sparkles` AI chat avatar) and
  `ic_notification.png` (monochrome white sparkle for the status bar). The
  notification small icon is referenced in `lib/core/notifications/notification_service.dart`
  via `@mipmap/ic_notification`. Do NOT use `flutter_launcher_icons` — it is not wired
  up and would overwrite these hand-generated assets. Keep the launcher glyph in sync
  with the chat AI avatar if that icon changes.

## Chat working state

- `ChatController` (`lib/features/chat/chat_provider.dart`) drives the "working"
  indicator via `computeWorkingState`: working while `_optimisticBusy` (set by
  `send()`), or `_running` (server execution state from
  `session.execution.started` and `GET /api/session/active`), or the tail is a
  generating assistant message — never while `_aborting`.
- `session.execution.succeeded/failed/interrupted` clear the turn
  (`_onExecutionEnded`); a `load()` also clears `_optimisticBusy` when the server
  is not running and an `idle` item newer than the send is at the tail.
- `isTailGenerating()` looks only at the **last turn item** (user, assistant or
  idle): busy only for an assistant message with no error and no
  `time.completed`. An aborted turn (`error.type: "aborted"`, followed by
  `idle outcome: interrupted`) is finished.
- Stream deltas are buffered per part id and flushed every ~50ms.
- A failed `send()` surfaces its error in the composer and offers **Abort
  session**.
- `abort()` tears the UI down synchronously, calls `POST …/interrupt`, and keeps
  `_aborting = true` until `session.execution.interrupted` (or another
  execution-ended event) arrives, with a 30-second `_abortTimer` fallback.
- `load()` must not let a cache write failure reach its catch-all (which forces
  `working: false`): the cache write has its own `try`.

## Releases

Releases are triggered by git tags. The CI/CD pipeline (Codemagic) picks up
tags matching `v*` and builds + publishes the release automatically.

**Important:** the Codemagic workflow is defined in the **Codemagic UI**, not
in this repository — there is no `codemagic.yaml` file here. Do not create or
expect a pipeline config file in the repo; build, signing, and store
submission settings live in the Codemagic project dashboard. The repo only
provides the git tags that trigger it.

The workflow is:

1. Bump `version:` in `pubspec.yaml` (format: `X.Y.Z+N`).
2. Commit the version bump along with all other changes.
3. Tag the commit: `git tag vX.Y.Z`
4. Push the commit and tag: `git push origin main --tags`

That's it — no manual GitHub release creation needed. Codemagic handles the
build, signing, and store submission.

## Layout

```
lib/
  main.dart              # ShadcnApp root, theme, router, app-lifecycle refresh
  app/                   # router, theme
  core/
    api/                 # opencode_client, sse_client, endpoints, providers
    models/              # data models (hand-written fromJson/toJson)
    notifications/       # local notification service (permission + form alerts)
    storage/             # connection + settings persistence
  features/
    connection/          # server setup, connection state, settings screen
    sessions/            # sessions list, project grouping, workspace selection
    chat/                # message thread + composer + streaming + tool chips
    permissions/         # permission approval (banner + sheet)
    forms/               # form/question answer sheet + banner
    models/              # model + agent selector
    files/               # file browser + diff viewer
  shared/widgets/        # reusable widgets (markdown, code highlight, sheets)
```