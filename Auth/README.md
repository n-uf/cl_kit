# ClaudeAuth

The Claude Code sign-in of a profile's ONE folder, in one Swift module. It answers one question: which account is this
folder signed in to, and is that verified or guessed. Around it: the folder's Keychain item names (never read here: an
app that reads the item passes its own `StoredSignInReader`), the watch for a changed sign-in, Claude Code's own
sign-in, renew and sign-out on the folder, its week reset (`WeekReset`: whether to offer it, and the Terminal script
that runs it), and Waiting on you (`Waiting`: the folder's Claude Code sessions that wait for the person) with the
settings writer that adds its hooks (`ClaudeSettings`).

It sits beside ProfileCore (`Core/`), above it: it imports ProfileCore (`AccountID`, `AccountIdentity`, the usage types), and
ProfileCore never imports it (ProfileCore stays Foundation-only, with no Keychain and no processes). It is built
as a static library after ProfileCore and Runs (`scripts/modules.sh`); cl_audit's app and cl_quick link it (cl_audit's
widget doesn't), each from its vendored copy of cl_kit.

Since 26.11.10 it holds only what both apps use. cl_audit took the Keychain read (`KeychainSignIn`, its reader) and
finding accounts on this Mac (`FoundAccount`, `FoundAccounts`, `AccountSources`, the desktop app's sessions and the
transcripts); cl_quick took `AccountKey` and the process trail (`ProcessTrail`, `FolderSignIn.answer(record:trail:)`,
`Authenticator.signIn(trail:)`). `RecordFile.read` and `SignedInAccount.filled(from:)` are public for them.

| File | What it holds |
| --- | --- |
| `Folder.swift` | `AuthFolder`: the folder's path, default or not (`~/.claude` however spelled), its record (`.claude.json`), its Keychain item names (`Claude Code-credentials`, or `-` and 8 hex of the path's SHA-256), the environment a `claude` run on it gets (no key or other provider; `CLAUDE_CONFIG_DIR` set, or unset for the default folder), and `isReady` (there as a plain folder; never made) |
| `Identity.swift` | `SignedInAccount` from each source (`record`: guessed; `process`, a running claude's `initialize` account, and `server`, Anthropic's reply about the sign-in: verified), `match` (ProfileCore's one seat comparison), `filled(from:)` (a verified word with the record's ids on its seat), and `FolderSignIn.answer`, Claude Code's account on the folder: `verified`, `seatNotKnown`, `guessed`, `differs` or `none`, and `numbersBelongTo`, whose the verified source's numbers are |
| `RecordReader.swift` | `FolderRecordReader`: the one `.claude.json` reader (oauthAccount's named fields only, bounded, parsed again only when the stamp moved, `generation` counting each change for every caller); `AuthTools.reader` and `SignInChangeWatch.look(_:folder:)` read through it; an instance the app owns |
| `StoredSignIn.swift` | `StoredSignInReader`: the one door to a stored sign-in, and `Login`, what it returns (a token with its expiry and plan, none, refused, unreadable; here since 26.11.11, its parser the app's); ClaudeAuth names no store and reads none |
| `WeekReset.swift` | `WeekReset`, Claude's week reset through Claude Code itself (the kit reads, counts and claims nothing). The gate: the folder record's cached features (`cachedGrowthBookFeatures ?? cachedFeatureFlags`, named keys only, read as cl_quick's gate read it: links on the way resolved, O_NONBLOCK | O_NOFOLLOW, fstat a regular file), offered when `tengu_cedar_ember` is on, `tengu_nifty_lemur` isn't, and the chosen object's stamp is under 24 h old, at most 5 min ahead and newer than the app's last sign-in, passed in as `notBefore` and never kept here (`flags`, `on`, `offered`, and `Gate`, read again only when the opened file's mtime, size or inode changes). The threshold: the week reading 95% or more (rounded, as it shows), or the week (or a window not said) holding the account back, never a 5-hour-only full; from a display value never without numbers, signed out or with a sign-in to fix (`wanted`). The command `claude "/limit-reset weekly"` (`command`, `arguments`) and its Terminal script (`scriptLines`, `writeScript`: home, the provider variables unset, CLAUDE_CONFIG_DIR set and the folder checked again, a link however spelled refused, or unset for the default folder, then an end mark; every value quoted) |
| `Settings.swift` | `ClaudeSettings`, the profile's `<folder>/settings.json` edited with care: read with every check (never through a link or a hard-linked file, a plain file this user owns, writable with its folder and no lock flag, at most 1 MB, JSON with an object on top; the Claude Code folder never made), `Edit.append` and `Edit.remove` (with `prune`) planned in memory as a `Change` (`before`, `after`, the exact text `added` and `removed`), then `apply`: only if the file is still `before`, after an owner-only backup, through a temp file and an atomic rename, its mode, extended attributes and access list kept, on disk (F_FULLFSYNC, the folder too), its own stale temp files swept. Format-preserving (the user's bytes kept, ours spliced in their layout; added then removed gives the file back byte-identical, except an empty list or object the person had on the pruned path), every plan checked strictly (a boolean never a number) against the same edit on the parsed file. Generic: a permissions editor uses it for `permissions.allow` |
| `Waiting.swift` | `Waiting`, the sessions that wait for the person. `Event` (one log line: `w1`, ms, event, reason or `clear`, session, pid, attended, the folder escaped; under 512 bytes), `Row` (session, `Reason`: needsPermission, question, finished, paused, failed; `since`, the folder and its last name, pid, attended; `id` = session + reason), `State` (the pure reducer: one row per session, the reason its latest, an event older than the session's last clear ignored; `rows(now:look:)`, `settle`), `keeps` (an hour at most; the process gone; Claude Code's status set since the row began, by its `statusUpdatedAt` or else the file's time, saying another session, busy, or idle while it asked), `SessionFile` (sessions/<pid>.json read tolerantly, its `entrypoint` too), `Sessions` (the looks: `kill(pid, 0)`, then the status file, its going away once seen meaning the end), `Log` (read from where it stopped, partial lines held, rotated at 512 KB to `<log>.1`, read again at launch), `Board` (one profile's rows with an injected clock, each with its session's `entrypoint` from the look already made (`claude-desktop`: the app's own rule for a Finished notification); `arrived`, the rows to tell the person about: an id at a time not told before, at launch only those under 2 min old; the helper's pending marks of sessions gone an hour swept) |
| `WaitingHooks.swift` | The hooks: `hooks` (Notification for its five ask kinds, UserPromptSubmit and PostToolBatch async; Stop, StopFailure and SessionEnd with a 1 s timeout), `helperScript` and `writeHelper` (zsh: its own time first, one line per event with one append, nothing printed, exit 0 always, nothing at all once the app's bundle is gone or the log is past `logCap`; a Stop with background tasks or session crons paused; a clear only for a session marked pending in `<log>.pending/` (marked before the line, refreshed by each wait; made at install, `preparePending` repairs it), never for a subagent's batch (an `agent_id` before `hook_event_name`), so most batches stop there; a Stop read up to 1 MB; the payload read by plutil for its named fields only), `command` (`[ -x '<helper>' ] && '<helper>' '<log>' <Event> '<app>'; exit 0`), `details` (the exact JSON added), `installed` (strictly), `planInstall`/`install` (refused below `minimumClaude`, 2.1.326, or with no version known; `claudeVersion(claude:folder:base:)` reads the app's own `claude`, not another install a session may run), `planRemove`/`remove` (exactly the entries naming that helper: whole groups, or entries one by one from a group someone edited; lists left empty pruned), and `hooksOff` (`disableAllHooks`, or `allowManagedHooksOnly` in an administrator's settings, its drop-ins, a device manager's profiles or the remote settings; those keys only). Two apps on one profile each keep their own entries, helper and log |
| `WaitingAsk.swift` | `Waiting.Ask`, answering a permission prompt from an app's buttons, a piece of its own beside the shared hooks: the one PermissionRequest entry (`mark`, `command`, `details`, `isInstalled(folder:)`, `installed`, `planInstall`/`install(helper:ask:cap:folder:backup:claudeVersion:)`, `planRemove`/`remove(folder:backup:)`; its `timeout` always set to the cap + 15 s (cap 0, `noDeadline`: 3600), `onFailure` unset; a copy by any app or version replaced, never doubled) and its zsh helper (`helperScript`, `writeHelper`) |
| `WaitingAskChannel.swift` | The app's side of that channel, Foundation only: `Request` (with its `digest`), `Decision`, `End`, `Ended`, `Update` and `Listener` (heartbeat renewed from the main queue, `start(every:queue:beatQueue:onChange:)`, `poll()`, `answer(id:_:)` writing `allow <digest>` or `deny <digest>`, `answer(id:answers:)` writing the answer form of a question, `stop()`; `Listener(folder:includesQuestions:)`, off by default: questions are listed only for a caller that asks; `Request.isQuestion`, `Request.questions` with `Request.Question` and its `Option`s, `Question.answer(choosing:)` and `answer(typed:)`) |
| `WaitingAskDisplay.swift` | `Display` and `Request.displayText` / `inputText`: what a person is shown before Allow, with line breaks counted ("⏎ 3 more lines") and control, bidi and invisible characters shown as `⟦U+XXXX⟧`; `needsFullView` says the summary alone isn't enough |
| `Watch.swift` | `RecordStamp` and `SignInChangeWatch`: another account signed in to the folder since the last look (signing out isn't a change) |
| `Runs.swift` | `ClaudeCommand`, `AuthRun` (renew's "Reply with OK." on Haiku, `claude auth logout`, the real runner), `SignInScript` (`claude auth login --claudeai --email` in Terminal; `Watch`, the files ClaudeSignIn follows; `write`, the owner-only file writer) |
| `Authenticator.swift` | `Authenticator`: one folder's sign-in behind one type, with every tool in `AuthTools` (the stored sign-in reader, the runner, Terminal, the launch guard, the record reader, the environment); `RecordFile`, the bounded record read (`read`, `oauthAccount`) |
| `ClaudeSignIn.swift` | `ClaudeSignIn`: a sign-in in a Terminal window, followed to its outcome (signed in or wrong account, as the app's word confirmed; unverified; declined; failed; stopped; timed out) and its window closed after it; one per app; the process guard and the folder's lock (`~/Library/Caches/n-uf/signin-<8 hex>.lock`); the app's verified word passed in (`Confirm`). Each run has its own script, `sign-in-<lock key>-<run>.command` (an older kit's `sign-in-<lock key>.command` is still recognised); a run that ends before its window showed leaves a closing script there while it waits for that window, and a start that isn't refused removes the other scripts left in the work folder |

## Rules

- **One profile, one folder.** Nothing here makes a Claude Code folder (a run on a folder that isn't there as a plain
  folder starts nothing: `folderNotReady`), and nothing copies or moves a sign-in or a Keychain item between folders.
  A brand-new folder for a new profile is made by the app before it asks for a sign-in.
- **No Keychain read.** The kit names the folder's item and never reads or writes it (the auth lint and the nokeychain
  suite hold this). Sign-out is Claude Code's own `claude auth logout`.
- **No token out.** The item's text stays in memory; only `Login`'s named fields come out. Nothing is printed, logged
  or written to disk (the auth suite's lint holds this).
- **Never another account's sign-in renewed in a profile's name.** `renew(expecting:)` runs only while the folder's
  record names that account (not another one, not nobody, not a record that can't be read).
- **Nothing sent elsewhere.** A `claude` run here never gets a key, a token, another provider, a base URL or extra
  headers from the shell (`AuthFolder.providerVariables`).

## Matching

One seat comparison, ProfileCore's `AccountIdentity.compare` (`SignedInAccount.match` asks it). The account first: by
the account ids when both have one (case doesn't count; never the address then), else by the address (case doesn't
count; both must have one). Then the organisation: its id when both have one, else its name (case doesn't count) when
both have one; none on either side is the same. An organisation only one side names (or an id on one side and a name on
the other) is `.seatNotKnown`: the same account, maybe another seat. A running claude names its organisation by name
and no ids; the record has both. `maybeSame` here is "not `.different`" (the watch, `isSignedIn(to:)`); ProfileCore's
`matches` is "`.seat`" (the headline). Renew asks for `.seat`.

## The account rule (decided 2026-11-22)

`FolderSignIn.answer` is Claude Code's account on the folder, one answer for both apps
([docs/design/platform-concept.html](../docs/design/platform-concept.html), section 4):

- **D1, signed in by an id or an address.** A record, a word or a reply that names an account id or an address is
  signed in (`isSignedIn`). A saved key still needs the id (cl_quick's `AccountKey`, its own since 26.11.10).
- **D2, two seats on one address.** A personal plan and a Team seat share the address and the account id; the
  organisation tells them apart, so a seat is (account id, organisation). Only one side naming an
  organisation is `seatNotKnown`: the verified word as it is, no ids, plan or organisation from the record.
- **D3, a verified word beats the record.** A running claude's own `initialize` account, or Anthropic's reply for the
  stored sign-in, wins over `.claude.json`, which is only a guess. When they disagree the answer is `differs`, and the
  numbers are the verified account's (`numbersBelongTo`), never moved to the record's. A running claude's trail (cl_quick's
  `ProcessTrail`, over `filled(from:)`) is that app's own since 26.11.10.
- **D4, two names.** The kit answers only Claude Code's account. Another sign-in an app has (cl_audit's Claude window)
  is that app's own question and name; nothing public here is called plainly "in use" (the auth lint holds it).
- **D5, organisation names in any case.** The organisation's id decides when both sides have one; else its name, case
  not counting.

One folder reader, `FolderRecordReader`, reads `.claude.json` for the account (named fields only, bounded, one stat per
look, parsed again only after a write). Its `generation` moves when the record names someone else: another account or
seat, a sign-in, a sign-out (a seat that was only not known isn't a change). Every caller keeps the generation it last
saw. `Authenticator.record()` reads through it when `AuthTools.reader` is set, and the watch through
`SignInChangeWatch.look(_:folder:)`: one parse per write for the whole app. The watch's own question stays narrower
(another account signed in; signing out isn't one).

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
exactly the file it published, and waits. It prints `allow` or the denial ("Denied from cl_quick") only for `allow <digest>`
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

## cl_quick fit

cl_quick never reads the Keychain: it knows the account from the running claude's `initialize` answer (`email`,
`organization` name: verified) and treats the folder's `.claude.json` as a guess. It passes no `StoredSignInReader`; its
`ClaudeSignIn.Confirm` is a short claude's `initialize` account. `SignedInAccount.process(_:)` takes the `initialize`
account, `FolderRecordReader` replaces its `FolderFiles`, its trail and keys are its own (`ProcessTrail`, `AccountKey`),
its sign-in script is `SignInScript.lines(..., removesItself: true)` with its own marker, and renew and sign-out are
there when it wants them. cl_audit adds its own Keychain reader and Anthropic's reply (`server`) as its verified word.
