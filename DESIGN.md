# Spark Motion & UI Design — "Paper"

## 1. Intent

Motion in Spark is functional, not decorative. Every animation must do at least
one of these jobs:

- **Orient** — show where a surface came from and where it goes back to.
- **Explain** — show cause and effect (this tap produced that change).
- **Notify** — draw the eye to something that needs attention, once.
- **Reassure** — show the app is alive while the agent works.

If an animation does none of these, remove it.

## 2. The paper metaphor

Surfaces behave like sheets of paper on a desk: they have weight, they settle,
they stack, and they never teleport.

| Paper behaviour | UI rule |
|---|---|
| A sheet slides over another | Pushed pages slide in over the previous page, which dims and shifts slightly back |
| A sheet settles when dropped | Entrances overshoot nothing; they decelerate into place with a soft settle (no bounce) |
| A sheet lifts before it moves | Pressed and dragged items raise (shadow + 1–2% scale) before travelling |
| Paper unfolds | Expanding content grows from its fold line (the chip or row it belongs to), top edge fixed |
| Paper is stacked | Sheets, toasts and the narration player are layers with consistent elevation order |
| Paper drifts, never snaps | Nothing appears or disappears in a single frame, except during streaming (see 7) |

Not literal: no page-curl, no paper textures, no skeuomorphic shadows. The
zinc/cyan shadcn look stays; only movement and depth change.

## 3. Motion tokens

All values live in `lib/app/motion.dart`. No inline `Duration`/`Curves`
literals (existing rule). Known offenders to migrate: the logo animation in
`connection_screen.dart` (400ms, `Curves.easeOut`), the thinking pulse in
`voice_mode_screen.dart` (1100ms, `Curves.easeInOut`), the copy-button reset in
`markdown_view.dart`.

Proposed set (reconcile with existing `Motion.fast/base/slow/ambient/shimmer`):

| Token | Use | Proposed |
|---|---|---|
| `Motion.instant` | Press feedback, toggles | ~90ms |
| `Motion.fast` | Small state changes, keyboard chase | ~150ms |
| `Motion.base` | Expand/collapse, banners, tabs | ~240ms |
| `Motion.slow` | Page transitions, sheets | ~340ms |
| `Motion.settle` | Curve: strong deceleration, for entrances | easeOutCubic-like |
| `Motion.lift` | Curve: quick acceleration, for exits | easeInCubic-like |
| `Motion.standard` | Curve: on-screen moves | existing |
| `Motion.spring` | Drag release, detents | critically damped spring, no bounce |

Rules: exits are ~25% shorter than entrances. Distance scales duration only
between tokens, never ad hoc.

## 4. Elevation layers

Bottom to top: page → pushed page → inline banners (offline, undo, follow pill)
→ composer → narration player → sheets → toasts. A higher layer always animates
over a lower one, never under it.

## 5. Patterns

### Navigation
- **Push/pop (`_stackPage`)**: incoming page slides from the right and fades in
  with `settle`; outgoing page shifts ~8% left and dims. Pop reverses with
  `lift`. Keep the edge swipe-back tracking the finger 1:1.
- **Root changes (`_rootPage`)**: cross-fade only.
- **Session open from the list**: the tapped row lifts (instant), then the push
  begins, so the cause is visible.
- **Successful connect → home**: the form settles away, home fades in, then the
  "Connected" toast rises. Order matters: destination first, confirmation second.

### Lists (projects, sessions, files)
- First load: rows fade and rise 8px, staggered ~20ms, capped at the first 8–10
  rows so long lists do not queue animations.
- Insert/remove (new session, delete, archive): the row unfolds or folds in
  height with a fade; neighbours slide to close the gap.
- Project expand/collapse: sessions unfold from under the project row; chevron
  rotates with the same token.
- Skeleton → content: cross-fade, never a hard swap.

### Chat
- New message bubble: fade + 6px rise, once, on arrival only (not for history).
- Tool chips: expand unfolds from the chip header; status changes
  (running → done → failed) cross-fade icon and colour.
- Reasoning block: same unfold as tool chips.
- Working indicator: a slow ambient pulse; it fades out, it does not vanish.
- Follow pill ("Following"/"Resume"): slides up from the composer edge when the
  state changes; a single soft pulse when new content arrives while paused.
- Undo banner, error banner, permission and form banners: slide down from the
  top edge of the composer area and push content, never overlap it.

### Sheets, toasts, player
- Sheets rise with `settle`, follow the finger on drag, and release with
  `spring` to open or dismissed. The barrier fades in step with the sheet.
- Toasts rise from the bottom, rest, then sink. A new toast pushes the old one
  up like a stacked sheet.
- Narration player detents (bar / half / tall) use `spring`; already close to
  this via `AnimatedSize`.

### Attention and notification
- Use motion once, then rest: a single pulse or nudge, never a loop, for
  permission requests, pending forms, and session errors.
- Destructive confirmations do not animate for attention; colour and wording
  carry that.
- Looping motion is reserved for genuine ongoing work: the working indicator,
  the equalizer, shimmer, the voice-mode pulse.

### Haptics
Pair with motion through `lib/shared/haptics.dart`: `selection` on list moves
and detent changes, `tap` on sheet open, `commit` on send/approve/delete,
`error` on failure. Fire the haptic at the start of the motion, not the end.

## 6. Accessibility

- Honour the system reduce-motion setting
  (`MediaQuery.disableAnimationsOf`): slides and unfolds become short fades,
  staggering and ambient loops stop, state changes remain visible.
- No information is conveyed by motion alone; every animated state also has a
  static indicator (icon, label or colour).

## 7. Performance constraints (non-negotiable)

These come from `AGENTS.md` and override any pattern above:

- Do not animate chat scroll during streaming; streaming pins with `jumpTo`.
- Never watch the whole `ChatController` from widgets that build messages; an
  animation must not widen a rebuild scope.
- No side effects in `build`; drive animations from `ref.listen` callbacks.
- Animate transform and opacity where possible; avoid animating layout on large
  subtrees. Height unfolds are limited to small, bounded content
  (tool payloads over `_autoExpandLimit` stay collapsed).
- Wrap continuously animating widgets in `RepaintBoundary`.
- Judge smoothness only with `flutter run --profile` on a physical device.

## 8. Rollout

1. **Tokens**: extend `motion.dart`, migrate inline literals, add the
   reduce-motion switch.
2. **Navigation and sheets**: `_stackPage`, sheet rise/drag, toast stacking.
3. **Lists**: entrance stagger, insert/remove, project unfold.
4. **Chat**: bubble arrival, chip unfold, banners, follow pill.
5. **Attention cues**: single-pulse notifications for permissions, forms, errors.

Each phase is verified in a profile build on the Samsung device, with the
streaming scroll tests (`test/streaming_scroll_follow_test.dart`) still passing.

## 9. Acceptance checks

- No dropped frames during a streamed reply with tool chips expanding.
- Every surface that appears has a visible origin and returns to it.
- With reduce-motion on, nothing slides or loops and nothing is lost.
- No `Duration(` or `Curves.` literals outside `motion.dart`.

## 10. Decisions and status

- **Tokens**: the proposed values replace the old ones in `motion.dart`
  (`instant` 90ms, `fast` 150ms, `base` 240ms, `slow` 340ms, plus `baseExit` /
  `slowExit`, `settle`, `lift`, `spring`). The overshooting `emphasized` curve
  was removed.
- **Sheets**: shadcn_flutter's `openSheetOverlay` supports drag-to-dismiss that
  follows the finger (`draggable: true`), used through `openAppSheet`
  (`lib/shared/widgets/app_sheet.dart`). Its open/close duration (350ms) and
  release curve are fixed inside the package, so they do not use `Motion`.
- **Toasts**: shadcn_flutter stacks toasts natively; `showAppToast` sets the
  entrance curve and duration from `Motion`.

Not yet implemented: edge swipe-back on pushed pages, fold/unfold on list row
insert and remove, the working indicator's fade-out, the follow pill's pulse
when content arrives while paused, tool-chip status cross-fade, and pulses on
session errors.
