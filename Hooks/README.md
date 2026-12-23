# ClaudeHooks

What an app puts into a profile's Claude Code settings, and what comes back through it: the settings writer
(`ClaudeSettings`), Waiting on you (`Waiting`: the folder's Claude Code sessions that wait for the person) and answering a
permission prompt from an app's buttons (`Waiting.Ask`). New in 2.0; until 26.12.5 all of it was in ClaudeAuth.

It sits above ClaudeAuth: it imports ClaudeAuth (`AuthFolder`, `SignInScript.write`, `RecordFile`), Runs and SafeFS, and
none of them imports it. **An app that used any of these types adds `import ClaudeHooks`;** the names and what they do are the
same. ClaudeAuth can't hand them on by itself (it would have to import the module above it).

| File | What it holds |
| --- | --- |
| `Settings.swift` | `ClaudeSettings`, the profile's `<folder>/settings.json` edited with care: read with every check (never through a link or a hard-linked file, a plain file this user owns, writable with its folder and no lock flag, at most 1 MB, JSON with an object on top; the Claude Code folder never made), `Edit.append` and `Edit.remove` (with `prune`) planned in memory as a `Change` (`before`, `after`, the exact text `added` and `removed`), then `apply`: only if the file is still `before`, after an owner-only backup, through a temp file and an atomic rename, its mode, extended attributes and access list kept, on disk (F_FULLFSYNC, the folder too), its own stale temp files swept. Format-preserving (the user's bytes kept, ours spliced in their layout; added then removed gives the file back byte-identical, except an empty list or object the person had on the pruned path), every plan checked strictly (a boolean never a number) against the same edit on the parsed file. Generic: a permissions editor uses it for `permissions.allow` |
| `Waiting.swift` | `Waiting`, the sessions that wait for the person. `Event` (one log line: `w1`, ms, event, reason or `clear`, session, pid, attended, the folder escaped; under 512 bytes), `Row` (session, `Reason`: needsPermission, question, finished, paused, failed; `since`, the folder and its last name, pid, attended; `id` = session + reason), `State` (the pure reducer: one row per session, the reason its latest, an event older than the session's last clear ignored; `rows(now:look:)`, `settle`), `keeps` (an hour at most; the process gone; Claude Code's status set since the row began, by its `statusUpdatedAt` or else the file's time, saying another session, busy, or idle while it asked), `SessionFile` (sessions/<pid>.json read tolerantly, its `entrypoint` too), `Sessions` (the looks: `kill(pid, 0)`, then the status file, its going away once seen meaning the end), `Log` (read from where it stopped, partial lines held, rotated at 512 KB to `<log>.1`, read again at launch), `Board` (one profile's rows with an injected clock, each with its session's `entrypoint` from the look already made (`claude-desktop`: the app's own rule for a Finished notification); `arrived`, the rows to tell the person about: an id at a time not told before, at launch only those under 2 min old; the helper's pending marks of sessions gone an hour swept) |
| `WaitingHooks.swift` | The hooks: `hooks` (Notification for its five ask kinds, UserPromptSubmit and PostToolBatch async; Stop, StopFailure and SessionEnd with a 1 s timeout), `helperScript` and `writeHelper` (zsh: its own time first, one line per event with one append, nothing printed, exit 0 always, nothing at all once the app's bundle is gone or the log is past `logCap`; a Stop with background tasks or session crons paused; a clear only for a session marked pending in `<log>.pending/` (marked before the line, refreshed by each wait; made at install, `preparePending` repairs it), never for a subagent's batch (an `agent_id` before `hook_event_name`), so most batches stop there; a Stop read up to 1 MB; the payload read by plutil for its named fields only), `command` (`[ -x '<helper>' ] && '<helper>' '<log>' <Event> '<app>'; exit 0`), `details` (the exact JSON added), `installed` (strictly), `planInstall`/`install` (refused below `minimumClaude`, 2.1.326, or with no version known; `claudeVersion(claude:folder:base:)` reads the app's own `claude`, not another install a session may run), `planRemove`/`remove` (exactly the entries naming that helper: whole groups, or entries one by one from a group someone edited; lists left empty pruned), and `hooksOff` (`disableAllHooks`, or `allowManagedHooksOnly` in an administrator's settings, its drop-ins, a device manager's profiles or the remote settings; those keys only). Two apps on one profile each keep their own entries, helper and log |
| `WaitingAsk.swift` | `Waiting.Ask`, answering a permission prompt from an app's buttons, a piece of its own beside the shared hooks: the one PermissionRequest entry (`mark`, `command`, `details`, `isInstalled(folder:)`, `installed`, `planInstall`/`install(helper:ask:cap:folder:backup:claudeVersion:)`, `planRemove`/`remove(folder:backup:)`; its `timeout` always set to the cap + 15 s (cap 0, `noDeadline`: 3600), `onFailure` unset; a copy by any app or version replaced, never doubled) and its zsh helper (`helperScript`, `writeHelper`) |
| `WaitingAskChannel.swift` | The app's side of that channel, Foundation only: `Request` (with its `digest`), `Decision`, `End`, `Ended`, `Update` and `Listener` (heartbeat renewed from the main queue, `start(every:queue:beatQueue:onChange:)`, `poll()`, `answer(id:_:)` writing `allow <digest>` or `deny <digest>`, `answer(id:answers:)` writing the answer form of a question, `stop()`; `Listener(folder:includesQuestions:)`, off by default: questions are listed only for a caller that asks; `Request.isQuestion`, `Request.questions` with `Request.Question` and its `Option`s, `Question.answer(choosing:)` and `answer(typed:)`) |
| `WaitingAskDisplay.swift` | `Display` and `Request.displayText` / `inputText`: what a person is shown before Allow, with line breaks counted ("⏎ 3 more lines") and control, bidi and invisible characters shown as `⟦U+XXXX⟧`; `needsFullView` says the summary alone isn't enough |
| `BoardWatch.swift` | `Waiting.BoardWatch`: a `Board` looked at the moment something about it changes, instead of every second or two |

## Watching, not polling

`Waiting.BoardWatch(board) { update in … }` and a started `Waiting.Ask.Listener` look when the kernel says something changed:
a line in the log, a status file, a request or an end mark in the ask folder (SafeFS' `FileWatch`: kqueue, `O_EVTONLY`), or a
session's or a helper's process ending (Runs' `ExitWatch`: `NOTE_EXIT`). A look every 30 seconds catches what the kernel can't
say: a disk that sends no events, a row an hour old, a request past its time.

- `Listener.start(every:)` is that look now (30 s by default; it was the timer, 1 s). An app that passes 1 still works and
  gains nothing by it: drop the argument.
- The heartbeat has a timer of its own (`Listener.beat`, 3 s): it says the app's main queue still turns, which no event can.
- An app with a timer around `Board.refresh()` hands the board to a `BoardWatch` and drops the timer.

## Waiting on you: answering a permission prompt (`Waiting.Ask`)

Only an app that shows Allow and Deny (cl_quick) uses this, for terminal CLI sessions only. It is a piece of its own: the shared Waiting hooks never name
PermissionRequest, their install and removal never add or take out its entry, and cl_audit keeps its list view only
("never answers for you") without any of it. Rows, reasons and the board are as they were.

What Claude Code does (tried live, 2.1.326 to 2.1.335): a PermissionRequest hook gets the request as JSON (cwd, session_id,
tool_name, tool_input, permission_mode, transcript_path, …; no tool_use_id) while the session draws its own dialog at once,
so a hook that waits blocks nothing. No output leaves the dialog alone. `{"hookSpecificOutput":{"hookEventName":
"PermissionRequest","decision":{"behavior":"allow"}}}` after a wait replaces it and the tool runs; `"deny"` with a `message`
denies it. A person who answers in the terminal first: a No or Esc sends the hook SIGTERM; a Yes sends it nothing, so
left alone the hook runs until its `timeout` or claude's exit (the helper's `moved()`, the status file and the transcript,
is what notices that answer).

**The entry.** One per Claude Code folder, whichever app or profile points at it: `install` takes out every entry whose
command starts with `Ask.mark` and adds one, so an older or foreign copy is replaced and two answering entries never
exist (which of two wins is undocumented). `timeout` is the helper's cap + 15 s (default 120 + 15; the cap is clamped to
5...900), never the 600 s default. A cap of 0 (`Ask.noDeadline`) means no deadline: the helper ends only when the app stops
beating, claude is gone, the person answered in the terminal (a Yes sends the hook nothing: `moved()` notices it by the
status file or the transcript; a No or Esc sends SIGTERM), so the buttons stay answerable as long as the dialog is open.
As a last resort the helper ends by itself after 3585 s (`Ask.noDeadlineHelperLimit`, as `timeout`), inside the entry's
`timeout` of 3600 (`Ask.noDeadlineTimeout`), the last backstop, never unlimited. 0 is always asked for explicitly (the default stays 120; an old or garbled cap is never 0). No
`onFailure`, no `async`, no matcher. Same writer as the shared entries
(`ClaudeSettings`: a backup, copyfile before the sync, never through a link, byte-identical back).

**The channel.** The app's ask folder is owner only (0700) with `heartbeat`, `req/`, `ans/` and `end/` (files 0600):

| File | Written by | Holds |
| --- | --- | --- |
| `heartbeat` | `Listener` | its pid; its modification time renewed every 3 s. "Listening" = younger than 10 s and the pid alive |
| `req/<id>` | the helper, whole (temp file, rename) | a header line (`a1`, id, ms, the helper's pid, claude's pid, its tty, the cap: plain digits, 1 to 900, or `0` for no deadline) and then the hook's JSON as it came |
| `ans/<id>` | `Listener.answer`, the first only | for a permission `allow <digest>` or `deny <digest>`: the word, a space, and the SHA-256 (64 lowercase hex) of `req/<id>` exactly as the listener read it (`Request.digest`); for a question `answer <digest>` and then one base64 line per question (see below) |
| `end/<id>` | the helper, before it removes its request | `answered`, `elsewhere`, `gone`, `timeout` or `ignored`; read once by `poll()` |

**Which sessions.** Only the terminal CLI, on a terminal. The helper asks only when the entrypoint is `cli`
(`CLAUDE_CODE_ENTRYPOINT`, else `entrypoint` in `<folder>/sessions/<claude pid>.json`, the field `Waiting.SessionFile`
already reads), claude has a tty, and claude's own arguments (`ps -o args=`) hold neither `-p` nor `--print` as a separate
word (`claude -p` from a terminal has the same entrypoint and tty as an interactive session, so the arguments tell). The
desktop app's Code tab, `claude -p` and SDK runs were never tried live and could stall to the cap, so they are deliberately
out until they are tried: for them the helper prints nothing at once and Claude Code's own dialog stays. Not asked at all either: input over 256 KB, an event that isn't PermissionRequest, a tool called
ExitPlanMode (a plan: not tried live), a tool name with a control
character or over 200 bytes. A question (AskUserQuestion) is asked, and answered another way: see "Answering a question". claude's pid is `CLAUDE_PID` when it names a live process, else the first ancestor that isn't a
shell (`Request.claudePid`; `tty` from `ps`).

**What the helper does.** Nobody listening (a missing or stale heartbeat, a dead pid, any folder or file that isn't a real
owner-only one of this user's) means no output, at once (10 to 20 ms). Otherwise it writes the request, keeps the SHA-256 of
exactly the file it published, and waits. It prints `allow` or the denial ("Denied by the person") only for `allow <digest>`
or `deny <digest>` with that digest, and nothing for any other answer (`ignored`): a request rewritten after it was
published, an answer for another file, a word without the digest. It stops and prints nothing, leaving its mark, when claude
is gone (`gone`), the heartbeat goes stale (`gone`), the person answered in the terminal (`elsewhere`), or its cap runs
out (`timeout`; a cap of 0 has no deadline of the app's, so `Request.expires` is `distantFuture`, and only the helper's
last-resort limit of 3585 s ends it that way). `poll()` ends a request whose helper is dead or that vanished, and one whose
pid still looks alive past `Request.staleAfter`: 30 s past the cap, or 3600 + 30 s with no deadline, so a request file left
by a killed helper whose pid was reused can't stay answerable. Before any decision is printed it looks once more (claude,
the heartbeat, the session), so a stale allow isn't printed. It removes its request and answer on every end, SIGTERM included; signals are ignored from the moment an
answer is read, so the mark and the output can't disagree.

**How it sees the person answer in the terminal.** The session's status file is the main signal and is looked at every
0.3 s without a fork unless its text changed to `busy` or `idle` (live, 2.1.335: caught within about 175 ms of a Yes in the
terminal, while the transcript lags 4 to 6 s; a No or Esc gets the hook a SIGTERM within about 80 ms, which ends it as
`gone`; a Yes sends the hook no signal, so this status look, `moved()`, is the signal for a terminal answer). Once the helper has seen the status `waiting`, any change from it to `busy` or `idle` ends the request, whatever
`statusUpdatedAt` says (so an answer within 1.5 s of the dialog is caught); while it has not seen `waiting`, busy or idle counts
only with a `statusUpdatedAt` more than 1.5 s after the request. The transcript is only a hint, and only its new complete
lines are read, from where the last read ended (a half-written line is read again whole; a 4 MB chunk with no line end is
scanned and skipped to the next one; nothing is read while its size hasn't changed). A `tool_result` line or a plain user line
ends the request only once the status isn't `waiting` (with no status file at all a `tool_result` still counts), because
parallel tools and subagents write both while the dialog is open. Claude Code gives the hook no `tool_use_id`, so no line can
be tied to this request's own tool; that is why the status file leads.

**Trust.** Processes running as the same user are trusted, and deliberately: such a process can already edit the person's
settings.json and hooks, run the tools, or press the keys, so the ask channel can't be made safe against it and doesn't try.
What it does hold: the folders and files are owner only and the helper trusts a file only when it is a plain file of this
user's, no link, small; the answer must carry the digest of the request the app showed, so an Allow can't land on a
request that was swapped after it was drawn (the helper's digest is of the bytes it wrote, hashed from memory, so a file
rewritten between its write and its hash can't be one an answer matches); the deny words are fixed; nothing is logged; the tool's input is in `req/<id>`
(0600, in a 0700 folder) and in the app's `Request.toolInput` only while the request is pending; an answer that arrives
after a request ended is never delivered. A recycled process id is covered only by the heartbeat's 10 s window (the helper
checks a pid with `kill -0`, and the app does too): a helper or claude whose pid was reused within that window can be
mistaken for the living one; after it the heartbeat is stale and nothing is asked.

**Showing a request (the rule).** The app never offers Allow on a view that isn't the whole text. `Request.displayText` (the
command, else the file, url, path or pattern, else the input) and `Request.inputText` (every field: one summary line, the
pretty-printed `full`) are `Display` values: the first line is the `summary`, and further lines are counted, not hidden
("⏎ 3 more lines"); every control, bidi, invisible or format character and odd space is replaced by its code (`⟦U+202E⟧`); a
summary is cut at 160 characters. The rule is one property of the request: **`Request.needsFullView`**, true when
`displayText` or `inputText` needs its full view (a second line, an escaped character or a cut), or when the input has fields
beyond the one shown and `description` / `timeout` (a Write's `content`, an Edit's `new_string`, a Bash's
`dangerouslyDisableSandbox`). While it is true the app shows `inputText.full` (and `displayText.full`) and enables Allow
only once it can be seen. A summary alone is never enough.

**For the app.** `Listener(folder:)`, `start(every:queue:beatQueue:onChange:)` (or `poll()` on a timer of its own): an
`Update` of the `Request`s waiting, the oldest first, and the `Ended` ones since the last look; `answer(id:_:)` (false: not
pending, the helper gone, an answer already given, the request file changed since it was read); `stop()` on quit. The
heartbeat is renewed on the main queue (`beatQueue`), so an app whose main thread hangs goes stale and the helper stops asking;
pass another queue only where there is no main run loop. `Request.toolInput` is the tool's input whole, as compact JSON text;
`toolInputObject` parses it. Still to confirm live: that Claude Code ignores a hook's answer after the session moved on (the
helper never sends one it knows is stale), and how a desktop Code tab, `claude -p` and an SDK run behave before they are let in.

**Answering a question (AskUserQuestion).** The one permission entry already has no matcher, so a question reaches the
helper like any request; only the early exit for it is gone (a plan, ExitPlanMode, is still never asked). Claude Code's
documented form: the hook allows the call and hands back `updatedInput`, the original questions plus `answers`, each
question's text mapped to the chosen option's label (several labels joined with `, `; a typed answer is its own text);
"allow" alone is not enough for these tools. Tried live (2.1.335): a hook that waited 8 s and then allowed with answers
left the question dialog usable in the terminal meanwhile, closed it by itself on the answer, and Claude continued with it.
Not tried live: a typed answer, several choices, several questions in one call, a person answering in the terminal first.

- **The answer form** (`ans/<id>`, `Waiting.Ask.answerForm(digest:answers:)`): `answer <digest>`, then one line for each
  question in the order of `tool_input.questions`, each the answer as UTF-8 in base64 (standard alphabet, padded, no line
  breaks). The digest is the request's, as for allow and deny. Limits: 1 to 4 answers (`maxQuestions`), each at most 2000
  bytes (`maxAnswerBytes`), not empty or blank (white space and format characters such as a zero-width space count as
  blank), no control character and no U+FEFF (an answer is one line: a typed answer with a line break is refused, not
  changed), the file at most 16 KB (`maxAnswerFile`) for this form. `allow` and `deny` read at most 80 bytes of the file, as
  before: `allow <digest>` with anything long after it is ignored.
  For a question `allow` and `deny` are ignored (`ignored`), and for any other tool the answer form is.
- **What the helper prints**: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow",
  "updatedInput":<the tool's input as it came, plus "answers">}}}`. It is built by `/usr/bin/osascript -l JavaScript`
  (JSON.parse and JSON.stringify; the request goes in on its input, the answers as base64 arguments, so nothing is parsed
  by key path, where a dot in a question breaks plutil). The keys of `answers` are the request's own question texts, never
  the app's; every question needs an answer; two questions with one text, a count that differs, a line that isn't base64 or
  UTF-8, or a tool input of another shape print nothing (`ignored`), and Claude Code's dialog stays usable in the terminal.
  The output is plain ASCII (every non-ASCII character as a `\uXXXX` escape), so the locale can't spoil it. A build that
  hangs is stopped after 15 s at most, and never past Claude Code's timeout for the entry counted from the helper's start
  (less 3 s for what follows), and only if the process is our own child and still that osascript. A copy of the request is kept next to it only while the build runs and is removed at every end.
- **Every guard is the same**: the digest of exactly the bytes the helper wrote, the second look at claude, the heartbeat
  and `moved()` before anything is printed, the cleanup and its mark, the heartbeat, the cap (cap 0: no deadline). The
  answer is built with the signals live, so a No or Esc in the terminal in the middle of it ends the request as before.
- **Whether `moved()` sees a question dialog the way it sees a permission one is not known.** It watches the session's
  status file: `waiting` seen and then `busy` or `idle` ends the request. Claude Code writes `waiting` for a permission
  dialog; that it does so for the question dialog too has not been tried live. If it doesn't, the request still ends on
  SIGTERM (a No or Esc), on claude's exit, on the app stopping, and on the transcript's `tool_result` line, which is how
  a Yes-style answer in the terminal would be noticed, a few seconds late.
- **For the app**: `Request.isQuestion`, `Request.questions` (text, header, options with label and description,
  `multiSelect`, in the order the answers go; nil for a question that can't be answered: none or over four, a repeated
  or empty text, an option with no label or a label another option of it has), `Question.answer(choosing:)` (the label, or
  the labels joined with `, ` in the order of the options; refuses an unknown label, a repeat, none, or two for a single
  choice), `Question.answer(typed:)`, and `Listener.answer(id:answers:)` (one answer per question; refused, nothing
  written, for a permission, a count that differs or an answer `answerForm` refuses; and `answer(id:_:)` is refused for a
  question). **An app draws a question only through `Question.displayText` and `displayHeader` and an option only through
  `Option.displayLabel` and `displayDescription`** (`Display` values: control, bidi, invisible and format characters shown
  as `⟦U+XXXX⟧`, a line break counted, never hidden), never `text`, `header`, `label` or `description` as they came, so
  what the model wrote can't change what the person reads. The answer sent is still the label as it came.
- **Questions are asked, and listed, only when a caller opts in; an old-style app is exactly as before.**
  `Listener(folder:includesQuestions:)` is off by default.
  - The helper's side: a started listener that includes questions writes `<ask>/questions`, a stamp like the heartbeat (its
    pid, owner only, renewed in the same beat). The helper keeps its old early exit for AskUserQuestion (no output, at once)
    unless that stamp is a plain owner-only file of this user's, fresh (`Ask.fresh`, 10 s), naming a live pid and the
    heartbeat's own pid. An app that doesn't include questions has no stamp, so for it the helper does what it did before
    questions existed, byte for byte.
  - What removes the stamp: `stop()` (only a stamp holding this pid), the start of a listener that doesn't include
    questions (whatever wrote it), and time: an app that quit, crashed or hung stops renewing it and it is dead within 10 s.
    While a question waits the helper looks at the stamp with the heartbeat, and once more before it prints: if it has gone,
    the request ends (`gone`), nothing is printed and the dialog stays.
  - The reader's side: `poll()` and the `Update` of a listener built the old way hold permission requests only. Such a
    listener leaves a question's file alone, never lists or answers it, and takes its end mark without a word; a helper killed
    in the middle of one leaves a file that listener sweeps once the helper's pid is gone. `Request.parse` is a parser of one
    file and reads a question like any other request.
