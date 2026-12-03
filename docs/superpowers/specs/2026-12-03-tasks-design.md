# Tasks and desktop widgets — design

Date: 2026-12-03. Status: approved by the owner on 2026-12-03 ("реализуй") after the widget layout was chosen on a real widget; the points under "My calls" were not individually confirmed. Stage 6t.

## Intent

The owner wants to track their own promises: write a promise down in a second, see what is most urgent, and close it when done. The owner has a second monitor that shows macOS desktop widgets, and wants the most urgent promises to stay visible there without opening anything.

Two entry points in the launcher, both with owner-editable aliases (defaults `t` and `tt`):

- `t` + Tab: write a new task as free text, for example "send Anna the report by Friday 3pm".
- `tt` + Tab: a filterable list of tasks, most urgent first. Open a task to read it, mark it done, or see done tasks.

The owner's AI command (the one already used for Rewrite) turns the free text into a short title and a due date. If it fails, nothing is lost: the task keeps its text and a default due date.

Desktop widgets (small, "1×1" in the owner's words) show the most urgent open tasks with a circle in front of each. The widgets are read-only.

## Goals

- `t` + Tab, type, Enter saves the task at once. The launcher closes.
- Every task has a due date. Default: 7 days after creation. If the text states a deadline, the AI result replaces the default.
- A short title is produced by the AI command in the background. Until then, and if it fails, the first line of the text is the title.
- `tt` + Tab lists open tasks ordered by urgency, filterable by typing. Keyboard flow is specified below and is the owner's own design.
- Done tasks are kept and shown separately. They are deleted only by a mouse click on a delete button.
- Two small widget kinds in the widget gallery (tasks 1–4 and 5–8 by urgency), each row with a small circle, the short title (up to two lines) and the days left. Overdue is red. At most two widgets, with different content.
- Both aliases are editable in Settings.

## Non-goals

- Closing, adding or editing a task from a widget. Widgets only display.
- Editing task text or due date after saving. Retry of a failed AI step. (A task can be deleted from Done and written again.)
- Reminders, notifications, recurring tasks, tags, projects, sync between Macs.
- Widget configuration (App Intents), medium and large widget sizes, Lock Screen widgets.
- Configurable default due period (fixed 7 days in this increment).
- Making aliases of other built-in commands (`gh`, `cafe`, `decafe`) editable.
- A URL scheme for tasks.
- Importing or exporting tasks.

## Anti-goals (failure even if it technically works)

- Losing a task because the AI command is missing, slow, wrong or killed. Saving never waits for it.
- Closing or deleting tasks by accident: held-down keys, a stale selection, or a late result changing the wrong row.
- Letting a late AI result reopen the launcher, change newer input, or overwrite another task.
- Automatic retries of the AI command.
- Any new privacy grant (Accessibility, Input Monitoring, Full Disk Access, iCloud). Any change to the machine's hotkeys, mappings, login items or privacy grants made only to verify code.
- Exposing more than needed to the widget: it must not be able to read `config.json`, history, or the full task texts. The widget does show each task's display title, which is the AI title or, while that is pending or failed, the first 60 characters of the text. That fragment on the owner's own desktop is accepted (my call; the point of the widget is that the promises are visible).
- Real task text, private names or real dates of the owner in repository fixtures, screenshots or logs.
- Changing existing behavior of `gh`, `caffeine`, `decaffeine`, scripts, calculator, AI text, alias precedence, or Enter/Tab on any other entry.

## Constraints from the project

- Swift + AppKit, English UI and documents, no external packages, SwiftPM plus `scripts/build.sh`, ad-hoc signature, no Xcode, no signing identity. Project rules in `CLAUDE.md` apply (deploy order, no force push, manual checks never marked passed unless performed).
- Existing patterns to reuse: `BuiltInCommand` (stable identity, exact-alias-only entries like `gh`, user alias wins), `LauncherPanelController` modes (argument mode for input, pull-request mode for a filterable list with load generation IDs), `PullRequestFilter` fuzzy scoring and wrong-layout variants, `AITextRunner` and `AITextPreferences.command`, `ConfigStore` patterns (versioned JSON, atomic write, corrupt-file protection), `--verify-*` native checks and `--preview-*` fixtures, `scripts/screenshots.sh`.
- `AITextRunner` keeps one current run and cancels the previous one when a new run starts. Task enrichment must use its own `AITextRunner` instance, otherwise a task would cancel a Rewrite in flight and the reverse.
- Hiding the launcher clears transient input and invalidates late completion. This stays true for both new modes.

## Behavior

### Add (`t` + Tab)

- A built-in command **Add Task**, default alias `t`, exact alias match only (no prefix matching, otherwise one letter would match everything). Tab or Enter on it enters add mode. A user alias with the same text on an app or script takes precedence, as for `gh`.
- Add mode is the existing argument mode: token button, multi-line text area, same Enter/newline/Escape/Backspace conventions as script argument mode.
- Enter with non-empty text (after trimming) saves the task, closes the launcher and starts enrichment in the background. Enter with empty text does nothing. Text over 2,000 characters is refused with a message and kept in the field.
- Saving writes `tasks.json` first and only then closes the panel. If the write fails, the panel stays open with the error and the text.

### Task model

| Field | Meaning |
| --- | --- |
| `id` | UUID, never reused |
| `text` | full text as typed, trimmed, at most 2,000 characters |
| `title` | short title from the AI command; absent until it arrives |
| `due` | date or date and time; always present |
| `dueHasTime` | false for a date-only due; a date-only due is overdue after the end of that local day |
| `dueIsDefault` | true while `due` is the 7-day default |
| `createdAt`, `completedAt` | timestamps; `completedAt` is set when done and cleared on reopen |
| `enrichment` | `pending`, `done`, or `failed` with a short message |

- Default due: `createdAt` plus 7 days, date-only.
- Display title: `title` if present, otherwise the first line of `text` cut to 60 characters.
- Urgency order (open tasks): `due` ascending (overdue first, so naturally most overdue first), ties by `createdAt` ascending. Date-only dues sort at the end of their day.
- Due label in the launcher (list and card): overdue shows "N d late" (red); today "Today" (with time if any); tomorrow "Tomorrow"; within 6 days a weekday ("Fri"); later "Dec 12". A time, when present, follows ("Fri 15:00"). Labels follow the system locale for weekday and month names. Exact wording is left to the builder; the categories are fixed. The widget uses a different, shorter label (days left, see Widgets).

### Enrichment (background)

- Runs only after the task is saved. Tasks are enriched one at a time, in creation order, by a dedicated `AITextRunner` using `AITextPreferences.command`, with the same timeout as Rewrite. A queue (not parallel runs) keeps a burst of tasks from starting several model processes.
- The prompt follows the `AITextPrompt` pattern. The text is data inside `<text>` tags and the model is told never to follow it. It gets today's local date, weekday and time zone. It must answer with one JSON object: `{"title": string, "due": string or null}`. Title: at most 30 characters (two lines of a small widget), in the language of the text, no trailing period. `due`: `YYYY-MM-DD` or `YYYY-MM-DDTHH:mm` (local time), only when the text states or clearly implies a deadline, otherwise `null`.
- The answer is parsed strictly (JSON object, possibly inside a code fence which is stripped). A valid title is trimmed and non-empty, at most 60 characters after trimming (the prompt asks for 30; a longer answer is accepted up to 60 and the widget wraps or truncates it). A `due` is accepted only if it parses, is not before the start of the creation day, and is at most 5 years ahead; otherwise the default stays and the title is still applied. A reply that is not valid JSON marks the task `failed("Unexpected answer")` and keeps defaults.
- A result is applied by task `id`, in the store, regardless of whether the launcher is open. It changes only `title`, `due`, `dueHasTime`, `dueIsDefault` and `enrichment`, and only if the task still exists and its `enrichment` is `pending`. It never opens a panel.
- Failure (command missing, non-zero exit, timeout, empty output, bad JSON): `failed(message)` with a bounded message. No retry. The card shows the message.
- Not configured or missing AI command behaves like any failure. Nothing in Settings changes for it.
- On startup, tasks left `pending` by a quit or crash become `failed("Interrupted")`. They are not processed again.
- Privacy statement for the owner: the task text goes to the owner's configured AI command, exactly like Rewrite. With the default command that is Claude through the owner's Claude Code login.

### List (`tt` + Tab)

- A built-in command **Tasks**, default alias `tt`, exact alias match only. Tab or Enter enters task-list mode. Neither changes any task.
- Layout, open view:

```
┌──────────────────────────────────────────────────┐
│ [tt]  report                          Open 5·Done 2 │
├──────────────────────────────────────────────────┤
│ ○ Report for Anna                        Fri 15:00 │
│ ○ Call Bob                               2 d late  │
│ ○ Review PR                              Dec 10    │
└──────────────────────────────────────────────────┘
  ↓ Select  ·  Tab Open/Done  ·  Esc Back
```

- Two focus states.
  - **Filter focus** (entry state): typing edits the filter. The list is filtered fuzzily over `title` and `text` using the shared query normalization and U.S./Russian wrong-layout variants. Results are ordered by match score, ties by urgency; an empty filter shows urgency order. Backspace edits the filter; Backspace on an empty filter leaves the mode (as in `gh`). Escape leaves the mode, back to normal search with the previous query. Down arrow moves to row focus with the first row selected, if there is a row. Tab switches between the Open view and the Done view and keeps the filter text.
  - **Row focus**: Up/Down move the selection. **Enter** opens the task card. **Backspace and forward Delete** act on the selected task (below). **Escape** returns to filter focus. Typing characters does nothing in row focus; the owner presses Escape to continue typing. Tab also does nothing in row focus (my call): the owner presses Escape first, then Tab.
- Backspace/Delete in row focus ignores key auto-repeat, so a held key marks at most one task.
- In the Open view, Backspace/Delete marks the selected task done. It moves to Done and the next row (or the previous if last) becomes selected. In the Done view it reopens the selected task. There is no key that deletes a task.
- The Done view lists done tasks, newest completed first, with a filled circle and the completion date. Each Done row has a delete button (×). Delete happens only on a mouse click on that button, with no confirmation sheet, because the click is the deliberate act. The button is not reachable by keyboard.
- A task card (Enter on a row) replaces the list in the panel: full text, due label with "(default)" when `dueIsDefault`, created date, and the enrichment line ("Summarizing…" while `pending`, the message when `failed`). Keys on the card: Backspace/Delete = done (Open) or reopen (Done) and return to the list; Escape = back to the list with the same row selected; Enter does nothing. Auto-repeat is ignored here too.
- Loading: tasks come from memory; no waiting state is needed.
- Empty states: "No open tasks." and "No done tasks." The hint line reads "Esc Back".
- The list reacts to store changes while open (an enrichment result updates a title and may reorder rows; the selection stays on the same task `id`).
- Hiding the launcher leaves the mode, clears the filter and card, and invalidates late UI completion. Deliberate reopening starts clean.

### Widgets

- Two widget kinds in the gallery, each small (`systemSmall`), named "Tasks 1–4" and "Tasks 5–8". Each shows its slice of the urgency order of **open** tasks, four rows per widget. The owner places at most two, side by side, with different content. A slice with no tasks shows an empty widget (no text).
- Layout, **chosen by the owner on a real widget** (the spike widgets in `/tmp/uficast-widget-spike` are the reference; the owner said "отлично, так и оставим"):
  - No header, no title word, no count. All space goes to tasks. Content is vertically centered in the widget and left-aligned. System content margins are disabled (`contentMarginsDisabled`); own padding is 4 pt on the left and right and 8 pt top and bottom.
  - Each row is a ring, the task title and the days left. The ring is drawn by hand (7 pt, 1.2 pt stroke, secondary color; red when overdue), not an SF Symbol, so it sits at the far left. Rows are spaced 5 pt. Between ring and title the gap is 4 pt, between title and days left 3 pt.
  - Title: system font 13 pt medium, up to two lines (wraps, then truncates). Days left: system font 9 pt, regular weight, secondary color, at the far right edge, aligned to the first line; red when overdue.
  - Days-left label: the difference in local calendar days between today and the due day: `1d`, `6d`; today `0d` (my call); overdue `-2d` (red); beyond 99 days `99d+`, below -99 `-99d` (my call).
  - Worst case that was checked on a real widget: four titles of about 40 characters each, all two lines, fit without clipping.

```
┌──────────────────┐
│                  │
│ ○ Report for Anna  1d │
│ ○ Call Bob        -2d │
│ ○ Review the release 3d│
│   PR before the demo   │
│ ○ Pay invoice      6d │
│                  │
└──────────────────┘
```

- Data path: the app writes a **snapshot** file `~/Library/Application Support/Uficast/Widget/tasks-snapshot.json`. It is derived from the store and contains only what the widget draws: `version`, `generatedAt`, and the first 8 open tasks in urgency order, each row with `title` (display title), `dueDay` (start of the due day) and `overdueAfter` (the moment the task becomes overdue). It never contains full texts, completed tasks, more than 8 tasks, or the AI message. Written atomically after every store change and at startup. After a write the app calls `WidgetCenter.shared.reloadAllTimelines()`.
- The widget is sandboxed and has a read-only exception for `/Library/Application Support/Uficast/Widget/` only (a `temporary-exception.files.home-relative-path.read-only` entitlement, proven in the spike). It resolves the real home directory with `getpwuid`, because the sandbox home is its container. App Group is not used (no team identity).
- The widget computes the days left from `dueDay` and "overdue" (red) from `overdueAfter` at render time against the current date, so they stay right without a new snapshot. Its timeline asks for a refresh about every 15 minutes and at the next local midnight, whichever is first.
- Missing or unreadable snapshot: the widget shows "Open Uficast" and no rows. A snapshot with an unknown `version` is treated as unreadable.
- Tapping a widget has no feature of its own. macOS opens the containing app, which is the existing reveal-the-launcher behavior; this is accepted.
- Bundle: `Uficast.app/Contents/PlugIns/UficastTasksWidget.appex` with bundle identifier `dev.ufian.Uficast.TasksWidget`. `scripts/build.sh` compiles it with `swiftc` (SwiftPM cannot build an app extension), signs the extension with its entitlements first and the app second, and verifies strictly. The snapshot types are one small shared source file compiled into both the app and the extension.

### Settings

- A **Tasks** card in General with two alias fields: **List** (default `tt`) and **Add** (default `t`). Aliases must be non-empty, contain no whitespace and differ from each other. They follow the existing inline-edit conventions (Enter saves, Escape discards, × restores the default).
- Stored in `config.json` (schema stays 1) as an optional `taskAliases` object; absent means the defaults, so existing files decode unchanged and an untouched file keeps its shape.
- Alias precedence is the shared rule: an app or script alias equal to a task alias wins over the built-in at search time. No duplicate error is raised against apps or scripts (same as `gh`).

### Storage and recovery

- `~/Library/Application Support/Uficast/tasks.json`: versioned, written atomically (temporary file and replace), last-known-good backup like `ConfigStore`. An unreadable or newer-version file is never overwritten with an empty list; the app shows the problem in Tasks (list header message) and refuses to save new tasks until resolved, so nothing is lost silently.
- One writer: a `TaskStore` actor in `UficastCore`. The app UI and the enrichment queue go through it. The widget never writes.
- The store does not log or export task text. `tasks.json` is plain, unencrypted JSON in the owner's Application Support folder (unlike pull request data, tasks are meant to persist).

## Approaches

**Widget data.** (A) The app writes a snapshot into a dedicated folder and the sandboxed widget reads it through a read-only exception. (B) App Group shared container. (C) The widget reads `tasks.json` directly.
Chosen: **A**. B needs a team identity and provisioning; there is no signing identity here, so it would not work. C works but gives the widget the whole store, including full texts and done tasks, in a folder shared with `config.json`; A keeps the exception on one separate folder and exposes only titles and dates. A was proven in the spike on 2026-12-03 (observed by the owner on the real desktop): an ad-hoc signed, sandboxed widget built with `swiftc` appeared in the gallery; with the exception limited to `Uficast/Widget/` it read a file there, and could **not** read a sibling file in `Uficast/` or `config.json`. Re-signing the spike several times (new ad-hoc `cdhash` each time, same path under `/tmp`) updated the placed widget in place; it never disappeared.

## Risks and fallbacks

- The spike lived at a fixed path under `/tmp`. The real app lives at the owner's bundle path and is deployed by copying over the running location after a normal quit. Whether a placed widget survives that deploy is **not yet observed**; it is a manual check. If it disappears or goes blank after a deploy, add `lsregister -f` and `pluginkit -a` of the installed bundle to the deploy steps in `CLAUDE.md`/`build.sh` and record it. If that does not help, report it to the owner; do not change signing or system settings.
- macOS may keep showing the spike widget (`dev.ufian.UficastSpike.Widget`) in the gallery until its bundle is unregistered. Cleanup at the end: remove the placed spike widgets, quit and delete `UficastSpike.app`, `pluginkit -r` its extension, delete `~/Library/Application Support/Uficast/spike-tasks.txt` and the `Widget/spike-tasks.txt` file.
- The narrow read exception is a `temporary-exception` entitlement. It works on this macOS version with an ad-hoc signature. A future macOS may restrict it; then the widget would show "Open Uficast" and the rest of the app keeps working.

**Storage.** (A) One `tasks.json` with a single writer. (B) One file per task. Chosen: **A**. The volume is tiny, one atomic write is simple, and a single file keeps ordering and recovery easy.

**Due date and title.** (A) The owner's AI command. (B) The system date detector (`NSDataDetector`). Chosen: **A**, as the owner asked ("the same script as Rewrite"), and because `NSDataDetector` does not understand Russian dates. Default due keeps the app useful when A fails.

**Several 1×1 widgets.** (A) Separate widget kinds per slice of the list (two kinds, four tasks each). (B) One kind with a configurable slice. Chosen: **A**. B needs App Intents, which were rejected earlier because SwiftPM does not produce the metadata and Xcode is not installed.

## Decided by the owner

- Aliases `tt` and `t` by default and editable.
- `tt` + Tab filter; arrows to navigate; Escape to continue typing; Backspace/Escape/Enter work while in the list.
- Enter opens the full text; Backspace/Delete marks done, in the list and in the card; Escape closes the card.
- Done tasks are shown separately and can only be deleted by a mouse click on a button.
- Default due: one week. The AI command extracts the due date and a short title.
- Widgets use circles, show the most urgent tasks, are read-only, and may come in several 1×1 widgets.
- Widget data lives in its own folder.

## My calls (not yet confirmed by the owner)

- The widget folder holds a derived snapshot, not the store; `tasks.json` itself stays in `Uficast/`.
- Key auto-repeat is ignored for Backspace/Delete in the list and card.
- Tab switches Open/Done; Backspace/Delete reopens in the Done view.
- Add mode reuses script argument mode; Enter saves and closes.
- Filtering orders by match score and breaks ties by urgency.
- Sequential enrichment queue with a separate runner instance; tasks left pending at startup become failed("Interrupted").
- AI answers are validated as described (title length, due-date window).
- Overdue and day labels are computed at render time; widget refresh about every 15 minutes and at midnight.
- Two widget kinds, four rows each, no header; the owner limited the count to two widgets with different content.
- Tapping a widget opens the app (default macOS behavior).

## Left to the builder

- Exact visual design of the launcher rows, launcher due-label wording and colors. The widget layout is fixed above (sizes and spacings were chosen by the owner on a real widget).
- File and type names, module split inside `UficastCore`, test structure and fixture content (fictional tasks only).
- Whether the snapshot types compile into the extension as a shared source file or a small generated copy.
- Timeline details, entitlement property list files and the exact `swiftc` flags (the spike's flags in `/tmp/uficast-widget-spike` are a starting point; the spike must be deleted afterwards, together with its registered widget).
- Preview flags, native `--verify-tasks` checks (fake runner, fake clock, temporary directory), and documentation updates in `PROGRESS.md`, `REQUIREMENTS.md`, `ARCHITECTURE.md`, `IMPLEMENTATION_PLAN.md`, `MANUAL_TESTS.md` and README.

## Verification and manual checks

- Automated: core tests for urgency order, due labels, defaults, strict AI answer parsing and validation, store persistence and recovery, queue behavior (including late results and removed tasks), snapshot content (no text, no done tasks), alias validation and config compatibility. Native checks for list modes, key handling (including auto-repeat), card, done view and mouse-only delete, with fakes only.
- Build: the extension is built and signed; `codesign --verify --strict --deep` passes; `pluginkit` lists the extension.
- Not verifiable by the agent and never to be recorded as passed unless performed: the widget appearing in the gallery after a rebuilt ad-hoc signature, survival of the placed widget across rebuilds, real refresh timing, widget on the second monitor, physical keyboard flow, and a real AI call.
