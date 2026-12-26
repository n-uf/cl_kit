# Changelog

All notable changes to cl_kit are listed here, newest first. Calendar versions, `YY.M.R`, tagged `vYY.M.R` (see README ▸
Versions and release).

## 26.12.7

**What an app changes when it takes it:**

- **Take with `agent-usage` `v0.4.0`.** `CAgentUsageV2` and `CAgentUsageDirect` now carry `agent-usage` `0.4.0`'s headers (`au_v2_local_seat_key` and `verifiedIdentity`).
- **One more layer (`SafeNet`, `Net/`).** `kit_build` builds `SafeNet` and `kit_link` links it (as a dependency of `AppLifecycle`); an app whose build script stamps layer folders adds `Net`.

New and changed:

- **SafeNet**: new module for HTTPS-only, ephemeral, size-capped requests with explicit redirect control (`PublicClient`,
  `AuthenticatedClient`, `RedirectPolicy`) and process cache hardening (`SafeNet.hardenProcessCaches(bundleIDs:)`, disabling
  the shared `URLCache` and purging legacy `Cache.db` files through a held folder).
- **AppLifecycle**: `UpdateChecker` now sends requests through `SafeNet.PublicClient` with a `1 MiB` streaming response cap,
  strict same-origin HTTPS redirect policy, and no shared cache, cookies, or credential storage.
- **AppLifecycle**: `Redactor` replaced its regular expressions with a linear, zero-regex, 3-phase UTF-8 byte pipeline
  (`RedactorCore`, `RedactorSecrets`, `RedactorPaths`, `RedactorEntities`), covering prefixed/AWS keys, passphrases, secret
  flags, `Set-Cookie`/`Authorization` headers, spaced home paths, `/Volumes/` and `/opt/projects/`, fail-closed unknown
  dotfiles; 40/64-char hex digests are kept only when labeled.
- **Static gates**: `tools/static-gates.py` now fails closed on repo-wide secret scans, bans `Data` hashing
  (`Data.hashValue` / `Data.hash(into:)`), and bans shared `URLSession` and cache usage across modules.
- `ClaudeSignIn` no longer fails with `processesUnreadable` when a process merely starts or ends while the login guard reads the
  process table: a table with a hidden process, or none at all, is read again up to 3 times, 30 ms apart. One that stays
  unreadable still fails.
- **AgentUsageExchange no longer imports ClaudeAuth**, so an app without a Claude sign-in can use it. No call changes:
  `AuthFolder` and `SignedInAccount` are now names for ProfileCore's `ClaudeCodeFolder` and `ClaudeCodeAccount`, and `records:` takes any
  `ClaudeCodeRecords`, which `FolderRecordReader` is. Given none, the exchange reads the records itself, with the same answers but for
  a record file another user owns, which it doesn't take (nor does agent-usage).
- **AgentUsageExchange**: `Configuration.peerDiscovery` finds the other programs' stores, `<applicationSupport>/n-uf/<slug>`, on every
  call, so an app needn't list them (`PeerStores`, over SafeFS's new `PeerFolders`). Only plain folders of this user's that nobody else
  can write to, at most 16; `peers` stays, and each store is read once. Left out, nothing changes.
- **AgentUsageExchange**: `verifiedIdentity` on `UsageRecord` and `UsageResult`, agent-usage's optional word for how a writer knew whose the
  numbers are (`"bracketed"` or `"claimed"`); nil is left out of the JSON.
- **AgentUsageExchange**: `RefreshRequest.Source.antigravity(agy:home:)`. `home` is the one `agy` runs in, for a second profile; left out, it
  is the exchange's, as before.
- **AgentUsageExchange**: `localSeatKey(vendor:product:profile:machineId:)`, the key of a product's profile on this Mac. The headers are
  agent-usage 0.4.0's, so a library of another version is refused; `tools/agent-usage.sh link` also checks its `providers` variant
  (Claude, Codex and Antigravity, no direct read) when the folder has it.
- **ProfileCore**: `FreshnessPolicy`, one ladder for how old a number may be (fresh under 15 minutes, aging under 30, then stale; a full
  limit is held until it resets), and `PrimaryLimits.project`, the two limits a small surface shows out of several groups' (the worst
  of each, or a pinned group's).

## 26.12.6

**A SwiftPM package in the Swift 6 language mode, five new modules, and one place left that can carry a token.** The swiftc build
(`scripts/modules.sh`) and every suite stay while the apps move over.

**What an app changes when it takes it:**

- **`Login.token(String, expiresAt:, plan:)` is gone.** `Login` is `.signedIn(SignInMetadata)`, `.notFound`, `.denied` or
  `.unreadable`. `SignInMetadata(keyHash8:expiresAt:plan:)` takes the first 8 hex characters of the key's SHA-256
  (`AuthFolder.sha8(key)`) and is nil for anything else. A reader (cl_audit's) computes it where it has the key; the code that asks
  Anthropic with the key gets it from that module, not through `Authenticator.readSignIn()`. `StoredSignInReader` is `Sendable`.
- **`import ClaudeHooks`** in each file that uses `ClaudeSettings`, `Waiting`, `Waiting.Hook`, `Waiting.Ask` or its `Listener`. The
  names and what they do are the same; they moved out of ClaudeAuth, which can't hand them on (it is below ClaudeHooks).
- **More libraries.** `kit_build` also builds SafeFS, ClaudeHooks and AppLifecycle, and `kit_link` links them. A build that stamps
  its outputs or links the kit by name adds the three.
- **ProfileCore has a `Feed`.** An app module with one of its own (cl_audit's `audit_ui`) drops it, or names it in full where both
  are imported. The kit's is on the main actor.
- **`AddressPrivacy`, `AddressBlurStore`** are on the main actor (`@preconcurrency`: an app in the Swift 5 mode compiles as
  before). `AddressText` stays callable from anywhere. `AddressRevealGate(seen:)` and `click(counter:)` lost their default
  arguments to `AddressRevealGate()` and `click()`, which are on the main actor.
- **`Waiting.Ask.denyMessage`** is "Denied by the person" (it named an app). A helper already written says the old words until
  it is written again.
- **`Waiting.Ask.Listener.start(every:)`** is how often it looks whatever happened, 30 s by default (it was its timer, 1 s): it
  hears of requests and ends from the kernel. Drop an `every: 1`.
- `RunningProgram.write` hands the data over and returns at once: true no longer means the program has read it. `start` throws
  a `StartError`, and also when the same one is started again.

**Deprecated, to go in the next release:** `Freshness`, `AtLimit`, `Pace`, `Credits.parse` (agent-usage-model gives these worked
out) and `ClaudeAsk` (agent-usage owns it). They answer as before.

New:

- **Package.swift**: one library per module, by path, no dependency, no `unsafeFlags`. `swift test --parallel` runs `Tests/`.
- **SafeFS**: `Folder` (files by descriptor, whole writes, never through a link, clones), `TempFolder` (the one temporary folder
  agent-usage uses too), `DiskSize` (what deleting would give back), `FileWatch` (kqueue).
- **AppLifecycle**: `TrashWatch` and `TrashWatcher`, `LifecycleGate`, `DataRemoval`, `UpdateChecker`, `Doctor` and `Redactor`.
- **ProfileCore**: `ExactDecimal`, `SurfaceSnapshot.degraded(at:)`, `Feed`; every value is `Sendable`, `Level` is `Codable`.
- **Runs**: `RunningProgram.events()`, one `AsyncThrowingStream<ProcessEvent, Error>` for a whole run; no thread waits for it
  (DispatchIO, `NOTE_EXIT`), and no signal can reach a pid that was given to someone else. `ExitWatch`.
- **ClaudeAuth**: `AccountSwitcher`, where a switch of account stands; a word from an earlier switch changes nothing.
- **ClaudeHooks**: `Waiting.BoardWatch`, a board looked at as it changes.
- **AddressPrivacy, MenuRows**: `revealTrigger: .hover` or `.click` on every view (each keeps its default), and `privacy:` for a
  setting of the app's own. A menu row with `.click` needs no wrapper view.
- **tools/**: `package-mac.sh`, `ui-guard.sh`, `secret-scan.py` (its list is still empty) and `static-gates.py`, listed in
  `SHA256SUMS`. `nuf.yaml` runs the gates on a free Linux runner.

- **AgentUsageExchange**: the readings this user's programs share, over agent-usage's minimal library, for both apps. `UsageExchange`
  (an actor: `peek`, `publish`, `refresh`, `changes`, `close()`), typed records and results, `AccountBracket` and `SeatProof` (one check of
  whose a measurement is; nothing is published without it), `signInLocks()` for `ClaudeSignIn`. It takes the place of each app's
  `UsageCore` and `UsageExchange`.
- **AgentUsageDirect**: reading with the app's own credential, over the consumer library, for cl_audit alone. `DirectReader`,
  `CredentialSource`, `HTTPTransport`, `UsageRules`. It resumes on every start, and a saved reader that can't be used is put aside.
- **tools/agent-usage.sh**: the two modules checked against the library, which stays out of the repository (`AGENT_USAGE_LOCAL`).

Under it: `NSLock` is `OSAllocatedUnfairLock` everywhere; no `nonisolated(unsafe)`.

Checks:

- `nokeychain`: all six layers, `Login`'s symbols, and the source of every module read for a Keychain call or a token's carrier.

## 26.12.5

**ClaudeAuth: a stopped sign-in's slow window no longer stays open or gets in the next sign-in's way.** No public name
changes. **cl_audit and cl_quick must take the release together.**

- Each run has its own script, `sign-in-<folder key>-<run id>.command` (was `sign-in-<folder key>.command`), so a window
  Terminal is slow to open never runs, overwrites or deletes the next sign-in's.
- A run that ends before its window showed (a stop, a timeout, `notOpened`) replaces its script with a closing script: it
  deletes itself and ends with 0, starts no login and holds no address and no folder. It stays while the late wait is on
  (until `startGrace` after the start, and at least 5 s after the end). Before, the script was removed, and such a window
  failed with "no such file" and stayed open.
- A start that isn't refused removes every sign-in script left in the app's work folder (each holds an address), but the
  closing scripts of late runs still waited for.
- A start is no longer refused with `windowStillOpen` by a late run of the same process on ANOTHER folder whose window has
  only just shown and was not asked to end: its own late wait ends it.
- Both shapes of the name are recognised by the login guard and by the sweep of Terminal's kept profiles.
- A stop (or a timeout) that comes after a window has shown and before its login has started now waits for the login, 2 s
  at most, before it ends the window, so the login isn't left running (`stopNow` can take that much longer then).
- **Taking it, both apps together:** an app without it doesn't recognise the new name. It then relies on the login's own
  environment, and refuses with `alreadySigningIn` where that can't be read; it leaves the newer app's Terminal profiles
  alone (each sweeps only its own work folder).
- **What an app's own suite adapts:**
  - A script's name built from the folder alone: add the run (`sign-in-<lockKey>-<run>.command`, the run as in `pidURL`'s
    name), or read the path from the window's `CommandString` (cl_quick's `Checks/signin`: its window and file-mode cases).
  - "No script is left" right after a run that ended before its window showed (`notOpened` too): the closing script is
    there until the late wait is over (cl_quick's `Checks/signin`: "its script is gone").
  - A script file's disappearance as the sign that a stop has landed: the file is replaced, not removed.
  - Profiles seeded with the old name stay as they are (cl_audit's `Checks/signin`): they are still swept.

Checks:

- `ask`: the stand-in claude without a terminal runs in a session of its own, so the suite passes when run from a terminal
  too; one check says so before the cases that rely on it. Nothing is spawned when the session or its streams couldn't be
  set up, and an interrupted `waitpid` is asked again.
- `ask`: a slow machine no longer fails the cases where a request is to stay or to end early. The request's 20 s cap ran
  out while the case's own counted loops were still going; the loops now go by the clock, and every case that isn't about
  the cap gives a cap far above its own work.
- `ask`: "the request stays" now means the helper has looked. Its short windows could end before one of the helper's passes
  was over; each now starts once the file's access time shows the helper read the change (2.5 s where it doesn't show).
- `claudesignin`: the three late-script cases check that the window's shell held the script (the shell says so itself), and
  "late quit" holds its script at a gate, not a half-second sleep inside `stopNow`'s 3 s. New cases: a window that opens its
  script only after the stop, the closing script and when it goes, the scripts a crashed app left, a late window showing
  just before the next start's open-window check, and the script name's one rule over generated names.

## 26.12.4

**AddressPrivacy: a hidden address is shown on a click, not on hover.** A breaking API change; vendoring apps adapt when they
take the tag. MenuRows is not touched.

- `BlurredAddress`: the pointer on a hidden address shows nothing; the cursor over it is a pointing hand, the one hint.
  A click shows it. It is hidden again by a second click, the pointer leaving it, a cut-off pointer (`hoverEnded`: focus
  lost, a menu tracking, the window closing, miniaturized, ordered out or covered: a window whose occlusion state no longer
  holds visible, a tooltip's window excepted), the view going away, a change of address, and `clickable` or the setting
  turning off (a cut-off reveal stays hidden until the next click). The pointing hand follows where the pointer is: it
  comes with a setting that turns hiding on under a resting pointer, and goes at a cut-off until the pointer comes back in
  (a closing window may report no exit, and the hand would stay over the whole app). The swap stays instant; the
  accessibility label still follows the setting, never the reveal. With the blur off there is no click handling and no
  cursor. There is no "Show address" accessibility action: no pointer would end the reveal.
- The click is the address's: a tap on the address does not reach the `Button` or `onTapGesture` row around it (proved by a
  check for a Button, a plain Button and a tap row). A pop-up `Menu` is the exception: its label opens on every click, and
  the menu's tracking ends a reveal at once. New `BlurredAddress(clickable: Bool = true)`: with `false` there is no tap
  gesture and no pointing hand, so the click reaches the parent, and the address stays blurred unless `revealed`; use it in
  a Menu's label (checked in a Button, a plain Button and a tap row).
- `AddressLabel` (an alert's address): the same. A click shows or hides it, the pointer entering shows nothing, the
  modal-alert poll only hides (pointer off the label, window not key or not visible, app not active), and a click that shows
  the address starts the poll again if it had stopped. `suppressed` is gone (a cut-off reveal stays hidden until a click).
  With the blur off the label passes a click on.
- Renamed, no aliases: `AddressHoverGate` is `AddressRevealGate`; `pointer(_:counter:)` is `click(counter:)` (shows or, when
  shown by a click, hides) and `pointerLeft()` (hides). `isOn(at:)`, `on`, `peek`, `sync(_:)` and `reset()` stay.
- **Migration for an app that revealed an address by hovering through the gate** (a key or a button with an address in its
  label, its own `@State var gate = AddressHoverGate()`):
  - Delete the app's outer gate, its `onHover` and its `revealed:` argument. `BlurredAddress` handles its own click and
    its own cut-offs; the app has nothing to pass.
  - Never call `click()` from an `onHover`: that would put hovering back (and a hover that enters and leaves would toggle it).
  - A click on the address inside a key no longer fires the key; a click beside the address still does. If the key must
    fire wherever it is clicked, keep the address out of its label or pass `clickable: false`.
  - In a pop-up `Menu`'s label pass `clickable: false` (the click opens the menu, whose tracking would end a reveal at once).
  - `revealed:` and `peek` keep working as the app's own reveal (a press-to-show key, say).
- Checks: the gate, real mouse events into a hosting view (show, second click, cut-off, address change, view gone, blur off,
  Button, plain Button, tap row) and into an `AddressLabel`.

## 26.12.3

**ProfileCore: `Pace`, the one pace rule for cl_audit and cl_quick.** Foundation only, no colours, no UI. An addition; nothing
else changes.

- `elapsed(_:_:now:)`: the share of a limit's window already gone, 0…100. It is nil with no reset time, or with a window of
  0 or less or one that isn't finite, and nil for a reset date that gives a share that isn't finite (no trap on NaN or
  infinity). Windows: `fiveHourWindow` (5 h) and `weeklyWindow` (7 days).
- `Verdict` (`ahead`, `onPace`, `spare`; Hashable) with `words`: "ahead of pace", "on pace", "room to spare".
  `verdict(used:elapsed:)` is ahead past +10 points, spare past −10, on pace at the edges.
- `shown(used:elapsed:stale:)`: when an app shows the pace chip. Not when a number is missing, the reading is stale, under
  1% of the window is gone, or the limit is full (`AtLimit.isFull`).
- `gone(_:)` ("N% of the window gone", rounded to the nearest whole number, held to 0…100) and `spoken(used:elapsed:stale:)`
  for VoiceOver: the gone words, plus the verdict's words only when the chip shows.
- Adopting it changes cl_audit's VoiceOver text for a full limit: it will say the gone words, which it leaves out today
  (README ▸ Pace).

## 26.12.2

**`Waiting.Ask`: a question (the AskUserQuestion tool) can be answered from an app's buttons.** The kit's part of cl_quick's
"answer a question from the Waiting on you list" (Auth/WaitingAsk.swift, WaitingAskChannel.swift, the ask suite). Additions
and one behaviour change: the helper now asks AskUserQuestion; ExitPlanMode (a plan) is still never asked.

- **Questions are asked and listed only on opt-in; an old-style app is exactly as before, helper and readers alike.**
  `Listener(folder:includesQuestions:)` is new and defaults to `false`.
  - The helper: a started listener that includes questions writes `<ask>/questions`, a stamp like the heartbeat (its pid,
    owner only, renewed in the same beat). The helper keeps its old early exit for AskUserQuestion (no output, at once)
    unless that stamp is a plain owner-only file of this user's, fresh (10 s), naming a live pid and the heartbeat's own pid.
    An app with no such stamp gets, for a question, what it got before this change, byte for byte. The stamp is removed by
    `stop()` (only one holding this pid), by the start of a listener that doesn't include questions, and by time: a quit,
    crashed or hung app stops renewing it and it is dead within 10 s. While a question waits the helper looks at the stamp with
    the heartbeat and once more before printing; if it is gone the request ends (`gone`), nothing printed.
  - The readers do not list AskUserQuestion entries for every caller, only for a listener that passes
    `includesQuestions: true`. A listener built the old way (every current caller) gets permission requests only from
    `poll()` and in its `Update`: it never lists a question, never answers one, and takes the end mark of one without a
    word (and sweeps one whose helper was killed). The one reader that is not a listing, `Request.parse` (one file in, one
    `Request` out), reads a question like any request; `Request.isQuestion` tells it apart. cl_audit does not use `Ask` and
    is unaffected.
- **The helper's answer.** A third answer form in `ans/<id>`: `answer <digest>` and then
  one line for each question, in the order of `tool_input.questions`, each the answer as UTF-8 in base64. For a question
  `allow` and `deny` are ignored (`ignored`, nothing printed); for any other tool the answer form is ignored. The answer file
  may be up to 16 KB for this form (each answer at most 2000 bytes, 1 to 4 questions); `allow` and `deny` still read at most
  80 bytes, as before (`allow <digest>` followed by line breaks or spaces past that is ignored).
  - An answer is refused when empty or only white space and format characters (a zero-width space), when it holds a control
    character or U+FEFF (a leading BOM is refused by its base64 prefix, because the decoder would drop it silently).
  - Extra fields of the tool input (a metadata object, null, booleans, nested arrays, numbers) are carried unchanged, and an
    `answers` the model supplied is replaced by the person's answers alone (checked).
  - Output: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedInput":
    <the tool's input as it came, plus "answers": {question text: answer}>}}}`, the form Claude Code documents for
    these tools (the chosen option's label; several labels joined with `, `; a typed answer as its own text).
  - The JSON is built by `/usr/bin/osascript -l JavaScript` (JSON.parse and JSON.stringify; no key path, so a dot, quote,
    backslash or unicode in a question's text is safe), not by python3. The keys come from the request's own questions; a
    count that differs from the questions, a repeated question text, an empty or blank answer, a control character, a line
    that isn't base64 or UTF-8, or an answer over 2000 bytes prints nothing (`ignored`) and the dialog stays usable in the
    terminal. The output is ASCII only (non-ASCII as `\uXXXX`), whatever the locale (the script itself is ASCII). A build that hangs is stopped after 15 s at most, never past
    Claude Code's timeout for the entry counted from the helper's start (`t0`, taken before the startup's forks: the cap plus
    15 s, or 3600 s with no deadline), less 3 s for the looks after the build (`buildSlack`). It is killed only while that pid
    is our own child and still the osascript; a build that can't be killed is never waited for or used (`ignored`, the cleanup
    tries again). The suite runs it for real: it stops the build's own osascript with SIGSTOP and checks that the helper
    ends by itself at that moment, prints nothing, ends `ignored` and leaves no osascript. The build is watched by the
    helper's own loop by the clock (every twentieth of a second; a `wait` can't time out), so the limit is exact and a
    SIGTERM during the build, even before its pid is known, kills it and ends the request. With no deadline the helper's
    last-resort limit of 3585 s also counts from `t0`.
  - Every guard is unchanged: the digest of exactly the written bytes, claude, the heartbeat and `moved()` looked at once
    more before anything is printed, cleanup and the end mark, the heartbeat, cap semantics (cap 0: no deadline). The answer is
    built with the signals live, so a No or Esc in the middle of it ends the request as before.
  - The session's status file during a question dialog is not tried live: `moved()` is the same look as for a permission, and
    whether Claude Code writes `waiting` for a question dialog is not known (see Auth/README ▸ Answering a question).
- **Swift API.** `Ask.answerForm(digest:answers:)` and `Ask.validAnswer(_:)` (validate and encode), the limits
  `Ask.maxQuestions` (4), `maxAnswerBytes` (2000), `maxAnswerFile` (16384), `buildLimit` (15), `answerWord`;
  `Request.isQuestion`, `Request.questions` (text, header, options with label and description, `multiSelect`; nil when it
  can't be answered: none or over four, a repeated or empty text, an option with no label or a repeated one),
  `Question.answer(choosing:)` (label or labels joined with `, `) and `answer(typed:)`; `Question.displayText`,
  `displayHeader` and `Option.displayLabel`, `displayDescription` (`Display` values: what an app must draw, so bidi, invisible
  and control characters can't change what the person reads); and
  `Listener.answer(id:answers:)`, which refuses (nothing written) a permission, a count that differs or an answer that
  `answerForm` refuses. `Listener.answer(id:_:)` (allow or deny) now refuses a question.
- **Checks.** The ask suite: AskUserQuestion is asked, ExitPlanMode never; a single question, multiSelect (joined labels), a
  typed answer, three questions, quotes, dots, backslashes, unicode and `__proto__` in the question text, an answer of exactly
  the limit; a wrong digest, a missing, empty, blank, extra, control-character, over-limit, non-base64 and non-UTF-8
  answer, a repeated question text, no or five questions, allow and deny on a question, the answer form on a Bash and an
  Edit request, a link; the output parsed as JSON with `updatedInput` carrying the original questions, ASCII, one line;
  the question ended by the session moving on, SIGTERM, the cap, cap 0 and a stale heartbeat; the Swift API; the listener
  with and without `includesQuestions`; the opt-in stamp (no stamp, stale, another pid, a link, taken away mid-wait or just
  before printing, written, renewed and removed by the listener); extra fields of the tool input and a model-supplied
  `answers`; allow and deny followed by 200 line breaks or spaces (ignored); SIGTERM in the middle of a build (waited for
  the build's copy of the request, then `gone`, no osascript left); BOM and format-character answers; the display escaping;
  a helper killed mid-question swept by a default listener.

## 26.12.1

- **`Waiting.Ask`: a cap of 0 means no deadline** (Auth/WaitingAsk.swift, WaitingAskChannel.swift, the ask suite). An app
  that wants its Allow and Deny buttons answerable exactly as long as Claude Code's own dialog is open (a live try timed out
  at 120 s while the person was still reading) asks for `cap: 0`; every non-zero cap behaves as before.
  - API: `Ask.noDeadline` (0), `Ask.noDeadlineTimeout` (3600), `Ask.noDeadlineHelperLimit` (3585) and `Ask.staleGrace`
    (30) added; `install(cap: Ask.noDeadline)` and `command(cap: 0)` produce it; `Request.hasDeadline` and
    `Request.staleAfter` added. `clamp(0) == 0`; any other cap is still brought into `capRange`, now `5...900` (was
    `5...540`), a negative one to 5, never to 0. The default cap stays 120.
  - Cap 0, the helper: no deadline of the app's. It ends on its real signals: the app's heartbeat goes stale or its pid is
    gone (within the 10 s heartbeat window, `gone`), claude is gone (`gone`), the person answered in the terminal
    (`elsewhere`: a Yes sends the hook no signal, `moved()` notices it by the session's status file or the transcript),
    and SIGTERM (Claude Code sends it for a No or Esc; request removed, mark left). As a last resort it ends by itself
    after 3585 s (`timeout`), inside the entry's `timeout`. An answer with the right digest is delivered as before. The
    helper takes `0` only as an explicit `0`; an old, missing or garbled cap argument (anything that isn't `0` or 1 to
    900) is still the default 120. It writes the cap into the header as plain digits (`007` as `7`).
  - Cap 0, the entry's `timeout`: 3600 (finite, the last backstop, never unlimited). Any other cap: the clamped cap + 15 s,
    so 900 gives 915.
  - Cap 0, the request header: the cap field is `0`. `Request.parse` is now strict about the cap for every value: it must
    be plain digits exactly as `String(cap)` writes them, 0 to 900 (so no `+5`, `033`, `+0`, `00`, `-0`, spaces, an empty
    or a missing field; over 900 and negative values are refused as before). `Request.expires` is `Date.distantFuture`
    for cap 0 (the app shows no deadline). `Listener.poll()` ends a request whose helper pid is dead or that vanished, and
    one whose pid still looks alive past `Request.staleAfter`: the cap + 30 s as before for cap > 0, and 3600 + 30 s for
    cap 0, so a request file left by a killed helper (SIGKILL, power loss) whose pid was reused can't stay an answerable
    phantom.
  - cl_audit uses the `Board`, its reader and `Listener` paths of Waiting but never `Ask`; nothing there changes. The
    shared entries, `Waiting.Row` and the `Board` are untouched.
  - **`SignInScript.write` (Auth/Runs.swift) no longer leaves a window.** It used to remove the file and then create it, so a
    hook firing in between could run a half-written helper and two writers could collide. It now writes a temp file of its
    own in the same folder (O_CREAT | O_EXCL | O_NOFOLLOW, 0700 or the asked mode, fchmod) and renames it into place: a
    reader sees the old file or the new one, a link at the end is replaced and never followed, and a process already running
    the old file keeps its inode. Nothing is written when the file is already there as a plain file of this user with exactly
    these bytes, this mode and no other name. Every caller (the helpers, sign-in and week-reset scripts, backups, the
    Terminal settings file) gets it; their contracts (owner only from the start, never through a link, false on failure) are
    unchanged. The auth suite checks it: a new file, the same bytes again writing nothing, another content renamed in with
    a reader of the old file unharmed, the wrong mode or another name made again, a link replaced, no folder or an unwritable
    one refused without a temp left, 150 rewrites under a reader that never sees a torn or missing file, and two writers.
  - Docs: where the header and README said a person's terminal answer isn't followed by the hook, they now say what was
    tried live (2.1.335): No or Esc sends the hook SIGTERM, a Yes sends nothing and `moved()` is the signal for it.
  - Checks: the ask suite gains the explicit 0 in `parse` (and the refused spellings, padded and signed ones for any cap),
    the unchanged expiry and dead rule for cap > 0, cap 0 pending at 100 s and one hour, gone past 3630 s and with a dead
    helper pid, `staleAfter`, the helper at cap 0 (still waiting past a deadline that would have ended a short cap, the
    answer still delivered, the app gone ending it within the heartbeat window with no output, SIGTERM ending it promptly,
    a garbled cap argument still the default, a padded one written plainly, the 3585 s limit in the script), and the
    entry's timeout for cap 0, 900 and 5000.

## 26.12.0

Answering a permission prompt from an app's buttons (cl_quick's "Waiting on you" list: Allow and Deny on a permission
row), the kit's part: one PermissionRequest hook entry, its helper, and the app's side of the channel. Additions only;
`Waiting.Row`, `Waiting.Reason`, the `Board` and the shared hook entries are unchanged, and cl_audit's list stays view
only: it never installs, removes or reads any of this.

- **`Waiting.Ask` (Auth/WaitingAsk.swift): the entry and its helper.** A piece of its own, beside the shared Waiting
  entries and not part of them.
  - One PermissionRequest entry per Claude Code folder, however many apps or profiles point at it. It is known by its
    start (`Ask.mark`, `: cl_kit_ask;`), not by the helper's path, so `install` takes out every marked entry (an older
    copy, another app's, one in a group the person edited) and adds exactly one; two entries that both answer would
    leave open which one wins (undocumented), so the kit never makes two. `isInstalled(folder:)` is true only for exactly
    one entry that can answer: a command, not async, a whole-second timeout.
  - `install(helper:ask:cap:folder:backup:claudeVersion:)`, `remove(folder:backup:)`, `isInstalled(folder:)`,
    `installed(helper:ask:cap:folder:)` (strict), `planInstall`, `planRemove`, `details`, `command`, `writeHelper`.
    Only cl_quick calls install and remove. The shared hooks never name PermissionRequest and their removal takes only
    entries naming their own helper, so cl_audit's install and turn-off neither add nor remove this entry (checked).
    Install is refused below Claude Code 2.1.326 like the shared entries (`Waiting.Refusal.claudeTooOld`). Edited
    through `ClaudeSettings`: a backup, copyfile before the sync, never through a link, the person's bytes kept, adding
    then removing gives the file back byte for byte.
  - The `timeout` is always set: the helper's wait plus 15 s (default cap 120, so 135; the cap is clamped to 5...540 at
    install), never Claude Code's 600 s default. `onFailure` stays unset.
  - The helper (zsh, `helperScript`): with nobody listening it prints nothing at once (a heartbeat file in the app's ask
    folder, fresh within 10 s and naming a live pid; the ask folder, `req/`, `ans/`, `end/` and the heartbeat each a real
    owner-only folder or file of this user, never a link); otherwise it writes the request whole (`req/<id>`: a header
    line, then the hook's JSON as it came) and waits for `ans/<id>`: `allow <digest>` prints the allow decision, `deny
    <digest>` prints a denial with the fixed words "Denied from cl_quick", anything else prints nothing. The digest is
    the SHA-256 (hex) of the request file the helper published, so an answer is for what the app showed (a request
    rewritten after publishing gets no decision). Only terminal CLI sessions are asked: the entrypoint (`cli`, from
    `CLAUDE_CODE_ENTRYPOINT`, else the session's status file) and a tty are required; the desktop app's Code tab,
    `claude -p` and SDK runs were never tried live and are deliberately out. It stops and prints nothing when claude is
    gone, the app stops beating, the session's status file says busy or idle since a moment after the request (the
    person answered in the terminal: the main signal, looked at every 0.3 s without a fork), a `tool_result` line or,
    once the status isn't waiting, a user line was written to the transcript (a hint: only new complete lines are
    read), or its cap runs out (120 s unless the install says otherwise). Before a decision is printed it looks once
    more. It removes its request and answer on every end, SIGTERM, HUP and INT included (signals are ignored from the
    moment an answer is read), leaving a one-word mark in `end/` first. It prints only the decision, drops stderr, logs
    nothing; the tool's input is in the request file (0600) until the helper ends. Input over 256 KB, another event,
    AskUserQuestion and ExitPlanMode (a question and a plan, not tried live), and a tool name with a control character
    are never asked.
  - Not known without a live session: whether a hook's answer after the session moved on is ignored by Claude Code (the
    helper never sends one it knows is stale). Tried live (Claude Code 2.1.335): `CLAUDE_PID` is set, the status file
    goes waiting then busy or idle, no user line is written to the transcript during a dialog, a terminal answer shows in
    the status file after about 1.5 s and in the transcript after 4 to 6 s.
- **`Waiting.Ask.Listener` and its value types (Auth/WaitingAskChannel.swift): the app's side, Foundation only.**
  - `Request` (id, session, cwd, tool, the tool's whole input as compact JSON text, permission mode, transcript, claude's
    pid and tty, the helper's pid, time, cap, `expires`; `parse`), `Decision` (`allow`, `deny`), `End` (`answered`,
    `elsewhere`, `gone`, `timedOut`, `ignored`), `Ended`, `Update` (the requests waiting, the oldest first, and the ones
    that ended since the last look).
  - `Listener(folder:)`: `start(every:queue:beatQueue:onChange:)` makes the folder owner only, begins the heartbeat (its
    pid, 0600, renewed every 3 s on the main queue, so a hung app goes stale) and feeds `onChange` when the requests
    change or one ended; `stop()` takes the heartbeat away (a stopped flag under the lock: a renewal already queued does
    nothing after it); `poll()` is the cheap pull; `answer(id:_:)` writes `allow <digest>` or `deny <digest>`, the first
    one only, for a request still waiting and whose file still hashes to `Request.digest`. A request whose file
    vanished without a word, whose helper died, or that has run 30 s past its cap ends as `gone`.
- **`Waiting.Ask.Display` (Auth/WaitingAskDisplay.swift): what a person is shown before Allow.** `Request.displayText`
  (the command, else the file, url, path or pattern, else the input) and `Request.inputText` (every field) as `Display`:
  a summary line, further lines counted ("⏎ 3 more lines"), every control, bidi, invisible or format character and odd
  space shown as `⟦U+XXXX⟧`, a cut flagged; `needsFullView` says the summary alone isn't enough. `Request.needsFullView`
  is the one property for the app's rule: true when either text needs its full view or the input has fields beyond the
  shown one and `description` / `timeout` (a Write's content, an Edit's new_string, a Bash's dangerouslyDisableSandbox);
  Allow is never offered on a view that isn't the whole text while it is true.
- **Review round 2 (the helper).** Once `waiting` has been seen, any change from it to busy or idle ends the request,
  whatever `statusUpdatedAt` says (the 1.5 s margin only while waiting was never seen); the request's digest is of the bytes
  the helper wrote, hashed from memory; `claude -p` / `--print` (claude's own arguments) is not asked; a `tool_result`
  line is gated like a user line (it ends the request only once the status isn't waiting, or when there is no status
  file); the transcript read passes over a 4 MB chunk with no line end and skips to the next one, and reads nothing while
  its size hasn't changed.
- **Checks.** A new suite, `ask` (410 checks), in `Checks/run.sh` and CI: the entry (once, replaced never doubled, its
  timeout, byte for byte back), the shared entries beside it in both orders, nobody listening (timed, a dozen ways), allow,
  deny, garbage answers, every early exit, SIGTERM, claude's pid, `Request.parse` and the listener. Silent and headless.
  Internal: `Waiting.removals(matching:events:in:)`, the removal walk the shared entries already used, for any entries a
  predicate names.

## 26.11.12

Waiting on you, in the kit for both apps (the operator, 2026-11-30: "Yes, build it"; the spec is cl_audit's
docs/design/waiting-on-you-sketch.html): a profile's Claude Code sessions that wait for the person, and the settings
writer that adds the hooks behind them. Additions only; no source breaks.

- **ClaudeSettings (Auth/Settings.swift).** A profile's `<folder>/settings.json`, edited with care and reusable (a
  permissions editor appends to and removes from `permissions.allow` the same way).
  - Read with every check: never through a link or a hard-linked file (a rename would split it), a plain file this
    user owns, writable (the file, its folder, no lock flag), at most 1 MB, strict JSON with an object on top; the Claude
    Code folder is never made. Each refusal has a short plain `reason` naming no app.
  - `plan([Edit])` makes a `Change` in memory (`before`, `after`, the exact text `added` and `removed`) and writes
    nothing; `apply(_:backup:)` writes it only if the file is still `before`, after an owner-only backup of it, through a
    temp file and an atomic rename: its mode, extended attributes and access list kept (owner-only when new), on disk
    (F_FULLFSYNC, the folder too), its own temp files left by a run that ended half-way swept.
  - Format-preserving: the user's bytes are kept and ours spliced in their own layout (indentation, CRLF, one line), so
    adding then removing gives the file back byte-identical, except an empty list or object the person had on a pruned
    path, which goes with ours. Every plan is checked strictly (a boolean is never a number) against the same edit on the
    parsed file, or refused (`unsafeEdit`).
- **Waiting (Auth/Waiting.swift, Auth/WaitingHooks.swift).**
  - The hooks: Notification for its five ask kinds (its matcher; permission_prompt, worker_permission_prompt →
    needsPermission; elicitation_dialog, elicitation_url_dialog, agent_needs_input → question), Stop (finished, or paused
    while background tasks or session crons run), StopFailure (failed), and UserPromptSubmit, PostToolBatch and
    SessionEnd (clear). The asks and clears run async; Stop, StopFailure and SessionEnd with a 1 s timeout.
  - The helper (`helperScript`, `writeHelper`): zsh, its own time taken first, one line under 512 bytes appended with
    one write, nothing printed, exit 0 always; the command runs it only while it is there and passes the app's bundle
    (`[ -x … ] && … '<app>'; exit 0`), the helper doing nothing once the bundle is gone or the log is past `logCap`
    (4 MB). A clear is written only for a session marked pending (`<log>.pending/<session>`, made by its wait before its
    line and its time refreshed by each wait; install makes the folder, `preparePending` repairs it), so most tool
    batches stop at a file test, and never for a subagent's batch (an `agent_id` among the fields before
    `hook_event_name`; a batch whose name isn't in its first 4 KB clears nothing), so a subagent can't clear the
    session's ask. A Stop's input is read up to 1 MB, plutil run only for the keys it names. Kept: the event, the
    reason, the session, the pid, attended, the folder, the time; never a message, prompt, tool input, answer or
    transcript path.
  - Install and remove (`planInstall`, `planRemove`, `install`, `remove`, `installed`, `details`): the app's own groups
    appended after the user's, known by the helper's path; removal takes out exactly those (or our entries alone from a
    group someone edited) and the lists they leave empty. Install is refused (`Waiting.Refusal.claudeTooOld`) below
    Claude Code 2.1.326 (`minimumClaude`) or with no version known; `claudeVersion(claude:folder:base:)` reads it. That
    is the app's own `claude`: a session started from another install (an older one on PATH, an IDE's) isn't checked.
    `installed` compares strictly. Two apps on one profile each keep their own entries, helper and log; give install and
    remove backups of their own. `hooksOff` reads `disableAllHooks` and `allowManagedHooksOnly` (an administrator's
    file, its `managed-settings.d/*.json`, a device manager's `com.anthropic.claudecode` profiles, the remote and the
    profile's settings; those keys only).
  - The rows: `Board(log:folder:now:alive:)`'s `refresh()` gives the rows (folder name, reason, since, attended, and
    `entrypoint`, where the session runs as its status file says, e.g. `claude-desktop`; the longest waiting first) and the ones `arrived` (an id at a time not told before, so a re-ask between refreshes is
    told; at launch only those under 2 min old), and sweeps pending marks of sessions gone an hour. Underneath: `Log`
    (from an offset, partial lines held, rotated at 512 KB to `<log>.1`), the pure reducer `State` (one row per session,
    an event older than the last clear ignored), `SessionFile` (sessions/<pid>.json read tolerantly, `statusUpdatedAt`
    its time) and `Sessions` (the pid, then the status file). A row goes on a clear, its process or status file gone, a
    status set since the row began (by `statusUpdatedAt`, else the file's time) saying another session, busy, or idle
    while it asked, or after an hour.
  - Not seen: an ask answered in under about 6 s; cloud, SSH and --bare sessions; a profile with hooks switched off.
    `since` is when Claude Code told the hooks (about 6 s after an ask). A subagent's own ask is cleared by the session's
    batch or its status, not its own batch; a background subagent's ask can't be told apart from the session's. A Stop
    over 1 MB whose background tasks come after that point logs as finished. To confirm live: whether a paused session
    reports busy, and whether a desktop-hosted session's status file names the same session id as
    CLAUDE_CODE_SESSION_ID.
  - Since the draft API the apps were sent (2026-11-30): `SessionFile.procStart` is gone (`updatedAt` and
    `entrypoint` are new); `planInstall` and `install` need `claudeVersion:`; `command`, `details`, `installed`,
    `planInstall` and `install` take `app:`; `hooksOff(folder:managed:)` takes a `Waiting.Managed`, not a path;
    `ClaudeSettings.Refusal` has `unsafeEdit`, `hardLink` and `notOwned`; `Row.entrypoint` and `preparePending` are new.
- **Checks.** A new suite, `waiting` (364 checks), in `Checks/run.sh` and CI: the writer in eight layouts and every
  refusal (a hard link, the safety net, duplicate keys), stale temps, extended attributes, the version floor,
  permissions.allow, hooks switched off (drop-ins, device profiles), the pending folder made and repaired, the helper
  run with zsh (a subagent's batch, an agent_id inside a tool's input, no event name in the first 4 KB, the mark before
  the line and refreshed, crons, a 400 KB Stop, the app gone, the cap, forty at once: forty whole lines), every event
  sequence, the status files and `statusUpdatedAt`, the log's rotation and the board (a re-ask between refreshes, the
  marks swept).

## 26.11.11

The week reset, in the kit for both apps (the operator, 2026-11-29: one rule, the threshold at 95%), and the token
parser moved to cl_audit. **Source breaks**: `Login.parse` is gone (cl_audit's own now), and `Login` moved from
ProfileCore to ClaudeAuth (a file that names it imports ClaudeAuth).

- **WeekReset (Auth/WeekReset.swift).** Claude's week reset through Claude Code itself; the kit reads, counts and
  claims nothing.
  - The gate, as cl_quick's `QCResetGate` and cl_audit's `WeekReset.on`: the folder record's cached features
    (`cachedGrowthBookFeatures ?? cachedFeatureFlags`, the whole object; named keys only; read as cl_quick's gate read it:
    links on the way resolved, then O_NONBLOCK | O_NOFOLLOW, fstat a regular file within `RecordFile.max`). It is offered when `tengu_cedar_ember.enabled` is the boolean true
    and `tengu_nifty_lemur` isn't on, and the chosen object's own stamp (`…At`, ms) is under 24 h old, at most 5 min
    ahead and newer than the last sign-in the app passes (`notBefore`). `flags(inJSON:)`, `flags(record:)`,
    `on(_:now:notBefore:)` and `offered(_:now:notBefore:)` are pure and take the clock. `Gate` is the same, with the
    record read again only when the opened file's mtime, size or inode (fstat) changes, a failed read never kept: one
    per app, which keys its last sign-in by `AuthFolder.recordPath`. The last sign-in is
    the app's own state, passed in as `notBefore` on each look; the kit keeps none, and judges the age at each look.
  - The threshold, one for both apps: `wanted(week:heldBack:)` and `wanted(_ display:, now:)`. A reset is wanted when
    the week reads 95% or more (`threshold`, compared rounded as the week shows: 94.5 is, 94.4 isn't), or the week (or a
    window not said) holds the account back. Never for a full 5-hour limit with room in the week. From a display value,
    never without numbers to show, signed out or with a sign-in to fix, and the week as it stands at `now`.
  - The command: `command` (`/limit-reset weekly`, never a bare `/limit-reset`) and `arguments`.
  - The script: `scriptLines` and `writeScript` (SignInScript.write: owner only, never through a link). It runs from
    home, unsets the provider variables, sets CLAUDE_CONFIG_DIR as `folder.path` is (the Keychain name is made from it)
    and checks the folder again, its trailing slashes taken off first so a link spelled `link/` is still a link (or unsets
    it for ~/.claude), runs `claude "/limit-reset weekly"`, then makes the end mark the app watches (none with the
    folder gone; the app clears a stale mark and stops waiting after a while). Every value is quoted. `removesItself`
    and a `title` line are optional; the app keeps its own way of opening Terminal, its menu item and key.
- **Login.** The type stays as the seam `StoredSignInReader` and `Authenticator.readSignIn` return, now in
  Auth/StoredSignIn.swift. Its parser (`Login.parse` and its hex decode) moves to cl_audit, the only app that reads a
  stored item: copy it from v26.11.10 Core/Login.swift as an extension. Core/Login.swift is gone.
- **Checks.** auth: the week reset (the gate on every case of both apps' suites, from bytes and from records: a FIFO,
  a link, a folder in the record's place, the shared gate seeing a change; the threshold at 94/94.4/94.5/94.99/95/100,
  a 5-hour-only full, held back by the week, no numbers, signed out, a passed reset; the script's lines, and the script
  run with zsh and a stand-in claude: a folder gone, a link with and without a trailing slash, a hostile folder, title,
  shown name and mark path arriving byte for byte with nothing run, never through a link). core: `Login.parse`'s checks leave with it (to cl_audit).

## 26.11.10

The kit slimmed down: it now holds only what both apps need, with small, necessary exceptions (the operator,
2026-11-29). Whatever only one app used moved into that app, copied from v26.11.9; whatever neither used is gone.
**Source breaks**: the moved and deleted API below, the short ask's `usage:`, MenuRows' `words:` and `usage:`, and the
build's keychain word. Both apps take this release together with their copies of what moved.

- **Moved to cl_audit:**
  - Core: `ReaderMachine`; Reading's `ReadingRules`, `UsageAnswer`, `UsageWindow`, `FetchState` and `SignInRead`;
    `StatusRecord`, `ResolvedAccount`, `StatusCodec`, `StatusAges` and `ProfileDisplay.of(record…)`; `ProfileLook` and
    `StatusFace`; `UsageParser`; and from Standby `AccountBook`, `AccountNote`, `StandbyHolder` and
    `StandbyTidy.apply`, whose tidy is now `StandbyTidy.merge([], into:…)` per profile. `apply` asked `recordOrgs` once
    for all the profiles: the copy keeps that by memoizing it across the profiles (the replacement handed over does).
    `AccountBook.sane` leaves with AccountBook; the kit keeps its own copy, internal, for `StandbyAccount`'s decoder.
  - Auth: `KeychainSignIn`, `KeychainSignInReader`, `AuthTools.systemWithKeychain` (Keychain.swift); finding accounts
    (`FoundAccount`, `FoundAccounts`, `AccountSources`, Discovery.swift and DiscoveryApp.swift, with `RecordFile.head`).
    The planned FoundAccounts fix (an organisation's name and type each from its own first record) goes with it into
    cl_audit.
  - Privacy: `AddressPrefs`, `UserDefaults`' conformance to it, and `AddressDefaultsStore` (AddressSetting.swift).
- **Moved to cl_quick:**
  - Run: `ClaudeFinder` and `ClaudeFound`; the short ask's `get_usage` reading (`ClaudeAsk.Window`, `Limits`,
    `limits(_:)`, `isoDate(_:)`).
  - Auth: `AccountKey`; `ProcessTrail` with `FolderSignIn.answer(record:trail:)` and `Authenticator.signIn(trail:)`.
  - Privacy: `AddressKeyLabel`.
- **Deleted (unused):** MenuRows' `MenuUsageLine`, `MenuRowWords`, `MenuAccountRow.usage`, the row view's `words:` and
  `color(_:)` and its usage line; `RateLimitEvent`, `LimitMessage` and `ReadingRules.clQuick`; the no-keychain build mode
  (`scripts/build.sh --no-keychain`, `kit_build OUT keychain|no-keychain`).
- **What stays and changed:**
  - `Refusal` stays, now in Core/Limits.swift. `Login` stays, now Core/Login.swift.
  - `StoredSignInReader` stays (Authenticator reads through it). `AuthFolder.keychainItems` stays (names only).
  - The short ask takes other control requests by subtype: `ask(…, also: [String])`, their answers in
    `Answer.replies[subtype]` (`Reply.response(Data)`, the response object as JSON, or `Reply.error`), `requestID(_:)`,
    `event(_:ids:)` with `.response(id:_:)`. `usage:`, `Answer.limits`, `usageError`, `usageID` and `Event.limits` are gone;
    `Answer.init` takes `replies:` in place of `limits:` and `usageError:`. `also` is for requests that only read. It is
    bounded: an output line over `lineMax` (1 MB) is dropped whole, a reply over `replyMax` (256 KB) is
    `.error("too large")`.
  - MenuRows imports AddressPrivacy only. `MenuAccountRowView.words` is gone: the tick and VoiceOver's words are the
    view's own `static` `tick`, `selectedWord` and `waitingWord`, which an app can no longer override.
  - `SignedInAccount.filled(from:)` takes nothing unless the two are the same seat. `RecordFile.read` clamps its cap (a
    negative one reads nothing; `Int.max` no longer traps).
  - `kit_build OUT [flags]`: the old keychain word fails loudly. `kit_build_menurows` needs only AddressPrivacy in OUT.
  - Public for the moved code: `RecordFile.read(_:max:)` and `SignedInAccount.filled(from:)`.
- **Checks:** each suite keeps what the kit still holds; the moved suites' code goes with the code (cl_audit: the
  reader, status record and face, UsageParser, AccountBook and the tidy's apply, discovery, the Keychain read,
  AddressDefaultsStore; cl_quick: the finder, AccountKey, the trail, get_usage's parse, AddressKeyLabel). `nokeychain`
  now checks the one build: no Keychain read and no session or chat reader in the libraries. The short ask's suite
  covers `also:` (a reply as it came, each request once, an error reply, two answered in reverse order, one never
  answered, a reply too large, a line too long). auth adds `filled(from:)`'s other seat and `RecordFile.read`'s caps.

## 26.11.9

MenuRows for cl_quick's stage 8, and the short ask's follow-ups from 26.11.8 (no app changes). No source breaks: new
parameters with defaults and new API; `MenuRowColumns.standard` and every row drawn without the new parameters look as
before.

- **MenuRows: the address's size.** `addressFont:` on `MenuAccountRowView` and its `item`, by default the menu's font
  (today's look): the address and the prefix are drawn in it, and the blurred stand-in, its room, the line height and the
  natural width follow it, so at one size every hidden address takes the same room (cl_quick uses 11.5 pt).
- **MenuRows: columns by the address.** `MenuRowColumns(addressX:)` puts the mark 13 pt before the address, never nearer
  than 4 pt to the edge (14 gives `.standard`, 27 cl_quick's look).
- **MenuRows: a row with no account.** `MenuAccountRow.add(_:note:hint:enabled:waiting:)` with `Marker.plus` ("Add an
  account…"), marked by its own flag (`isAdd`; only `add` sets it, so an account row with an empty address still draws
  the stand-in): the same metrics and pick as an account row, a second line from `note:`; its title and VoiceOver say its
  words alone, never "hidden address".
- **MenuRows: a waiting look.** `waiting: true` draws the text fainter than a disabled row's, and VoiceOver says
  "waiting" (`MenuRowWords.waiting`, the app's word); the row acts as `enabled` says.
- **MenuRows: the keyboard's stand-in.** `standInMenuLit(_:)` stands in for the menu's keyboard highlight (as
  `pointer(_:)` does for the pointer), so an app can check that arrowing away and back reveals nothing; both stand-ins are
  dropped when the row leaves its window or its menu closes.
- **The short ask after a timeout** (Runs): once `claude` is stopped, it waits up to one more grace for the output to end,
  so an answer it wrote as it ended is read. **Behaviour change:** when every answer asked for came that way the end is
  `.answered` (callers trust it); `.timedOut` only while an answer is still missing (what came is kept), `.exited` for an
  end with none, as before. A last line with no newline after it is read too. The documented worst case is now
  `timeout` + 3 × `grace` + 2 s (26.11.8 said 2 × `grace`).
- **Runs docs:** a running program's output reader, and `onExit`, wait for whatever still holds its output open (a child
  or grandchild), after the program itself has ended; `onTermination` hears that end. Run/README lists `onTermination`.
- **Checks:** the menurows suite gains each MenuRows addition; the runs suite a late answer after a timeout.

## 26.11.8

A patch: shared seats in the status record, the split's numbers for a caller that names their account, and the short ask's
end and its `initialize` answer for cl_quick (no app changes). No source breaks for ordinary use: the record's fields stay,
the rest is new API or a new parameter with a default. Two edge cases: a function reference to an initialiser that gained
a defaulted parameter (`Headline.Ages.init`, `Headline.Answer.init`, `ClaudeAsk.Answer.init`) has a new type, and
`ClaudeAsk.Answer`'s synthesized `==` now also compares `initialize`, `stop`, `exitStatus` and `signaled`.

- **Behaviour change: an older record's clash no longer hides the split.** cl_audit dropped "one profile per account"
  (an account may be several profiles': shared seats). `ResolvedAccount.clash` and `clashID` are an older build's,
  decoded only and never used: `ResolvedAccount.owner` sets `elsewhere: false`, and `ProfileDisplay.of` shows no clash from
  a record. So a record that carries a clash shows its split (no numbers, no plan) as one without it does, as cl_audit's
  own copy has it.
- **The split's numbers, for a caller that names their account** (opt-in): `Headline.Ages.splitShowsNumbersOwner` (and
  `StatusAges.of(pollMinutes:splitShowsNumbersOwner:)`), false by default so nothing changes unless asked. With it, in the
  split (the Claude app and Terminal on different accounts) the numbers are shown as their own account's (cl_audit names it:
  "<address> · Terminal"): `Headline.Answer` keeps the numbers and the plan, `ProfileDisplay` its usage, level, grey, full
  and what holds it back, and they act for that named account (a full limit there really holds its work back; an app's
  alert never names an account). With numbers to show, `none` is nil; without, it gives the real reason (hidden by age,
  not read), never `.split`. Another reading, an unconfirmed owner and a sign-in gone still win. The split is still said
  (`split`), so the app still draws its line. cl_quick has no split, and never reads or writes a record's clash.
- **The short ask's end** (Runs): `ClaudeAsk.Answer.stop` says which step ended `claude` (`byItself`, `inputClosed`,
  `terminated` by SIGTERM, `killed` by SIGKILL), with its `exitStatus` and `signaled`, heard as the process ends (not as
  its output ends: something it started may hold the output open), and a signal is sent only to a process still running.
  **Behaviour change:** the stop now runs step by step: the input closed, then SIGTERM only a grace later (it came at once
  before), then SIGKILL a grace after that; so `ask` can block up to `timeout` + 2 × `grace` + 2 s.
  `RunningProgram.closeInput()` closes a program's input alone, and `RunningProgram.onTermination` hears its end as the
  process ends.
- **`initialize` as it came** (Runs): `ClaudeAsk.Answer.initialize` (`Initialize`: the account object's named fields and
  the models' values, each nil when absent) and `ClaudeAsk.initializeAnswer(_:)`, so an account without a model list can be
  checked directly.
- **Checks:** the core suite gains a record with a clash that still splits, and the split with and without
  `splitShowsNumbersOwner` (in the headline, the display and `StatusRecord.shown`: numbers, level, grey, full, what holds
  it back, dated fulls past the hour, an old full left out, `none`'s real reason, and what still wins over it); the runs
  suite the stop step and exit status of each stand-in `claude` (input closed, SIGTERM, one that ignores it and is killed,
  one that quits), `initialize` as it came, `closeInput` and `onTermination`.

## 26.11.7

MenuRows, a new module: one menu bar account row for both apps (stage 8 of the platform concept, the kit part; no app
changes yet). No source breaks: a new module, nothing else in the kit changes.

- **MenuRows** (`MenuRows/`): one account row of a menu bar menu, from cl_audit's address row and cl_quick's standby row.
  It imports ProfileCore and AddressPrivacy only (and Foundation, AppKit), holds no rule of its own, names no app and
  never logs; nothing of ours imports it. Its API:
  - `MenuAccountRow`, the row as data: `prefix`, `address`, `inUse`, `usage`, `note`, `tag`, `hint`, `enabled`, `dimmed`,
    `marker` (`Marker`: a tick, or the standby look's hollow lamp);
  - `MenuUsageLine.of(_ display: ProfileDisplay, words:now:)`: the compact usage line from ProfileCore's display value
    (each limit's rounded percent in its level, the 5-hour part only where `hasFiveHour` lets it, a full limit's countdown
    instead, grey for old numbers; nil without numbers), its `parts`, `full`, `grey` and `words`;
  - `MenuRowWords` (`standard`: "5h", "Week", "full", "✓", "selected", or the app's own) and `MenuRowColumns` (`standard`:
    the tick in the margin, the address at 14 pt);
  - `MenuAccountRowView` (an `NSView`) and `MenuAccountRowView.item(_:words:columns:blur:pick:)`, the menu item: the
    address through AddressPrivacy (while addresses are hidden the one stand-in, blurred, sharp only while the row is lit
    and the pointer is on it; its room the stand-in's), the title and VoiceOver's label with "hidden address" in the
    address's place, the account in use as the item's `.on` state; a click closes the menu, then runs `pick` once the
    menu's tracking has ended; `refresh()` for a row kept across a change of the setting.
- **Build.** `scripts/modules.sh` gains `kit_build_menurows OUT` (after `kit_build` and `kit_build_privacy` into the same
  OUT) and `kit_menurows_link OUT`. Link order: put `kit_menurows_link`'s flags BEFORE `kit_privacy_link`'s and
  `kit_link`'s (ProfileCore), since a static library comes before the ones it needs. `scripts/build.sh` builds it too.
- **Checks:** the new `menurows` suite (in `all`, so in CI), its lint first (imports, no logging, no app named, imported by
  nothing of ours), with sample addresses: the usage line against display values, nothing of a hidden address in words or
  pixels, the pointer-only reveal, the tick, the item, the sizes.

## 26.11.6

Finding accounts on this Mac, each source a plain function (stage 9 of the platform concept, the kit part; no app
changes yet). No source breaks: all of it is new API.

- **One shape.** `FoundAccount`: one sighting of an account, named fields only (its id in normal form, the organisation's
  id, the address, the organisation's name and type as written, the plan, when last used, where it was seen).
  `FoundAccounts` puts sightings together first seen first, as cl_audit's account list does: each account's address and
  plan as written (an id that isn't UUID-shaped too), each organisation's name and type from one record, every seat
  (both ids UUID-shaped) in order, when each was last used, the ids a transcript names alone, accounts in the order seen.
- **The sources** (`AccountSources`, every path the caller's): a folder's record and its backups (`folderRecordFiles`,
  exact backup names), the Claude Code folders in a home (`claudeFolders`: links to folders included, never
  ~/.claude-switch), every ~/.claude* and claude-transplant switch record (`homeRecordFiles`), and their accounts
  (`records`, bounded reads).
- **Options, cl_audit's** (`Auth/DiscoveryApp.swift`): the desktop app's session folders (`appSessions`: names and dates,
  an agent record's address, at most 1 MB a record and none for an address already known) and the account ids
  transcripts name (`transcriptAccounts`: it reads chats). No link is followed in either.
- **The incognito build ships no chat reader.** `kit_build OUT no-keychain` (cl_quick's) now leaves out
  `Auth/DiscoveryApp.swift` as well as `Auth/Keychain.swift`; the nokeychain suite checks that ClaudeAuth holds neither
  reader.
- `RecordFile.head`: the first bytes of a regular file, never a FIFO or a device.
- **Checks:** the auth suite gains each source on a throwaway home with sample records (linked folders, backup names,
  bounded and linked records, the caps); the nokeychain suite checks for the session and chat readers.

## 26.11.5

The usage rules and the runner cl_quick still copies (stage 5 of the platform concept; no app changes yet). ProfileCore: no
source breaks, every addition is new API or a new parameter with a default.

- **The week-only rule.** `Usage.hasFiveHour(fiveHour:week:refusedOn:heldBack:)`, cl_quick's exact form, and
  `Usage.hasFiveHour(refusal:now:)` from the raw numbers (never `current()`'s; a plan without the window, `noFiveHour`, never
  shows it); `ProfileDisplay.hasFiveHour`, from the raw read.
- **What holds a profile back.** `AtLimit.heldBack` and `HeldBack`: the full limit (`blocker`, unchanged), else a standing
  refusal: the window the numbers leave (only one known: the other), `any` when both are known, the refusal's own window
  only when neither is. `ProfileDisplay.heldBack`, from the raw read and the refusal `make` is given.
- **Behaviour change, for callers that keep dated fulls (`datedFullStays`, cl_quick's ages) only:**
  - past `hiddenAfter`, `Headline.Answer.limit`, `ProfileDisplay.make` and `StatusRecord.shown` keep a full limit whose known
    reset is ahead, grey, until that reset (`Answer.datedFullOnly`): `ProfileDisplay.usage` is then non-nil (that limit only)
    and `none` nil; `ProfileDisplay.heldBack` keeps a refusal with a known end in the same way;
  - a dateless 100% read between `freshFor` and `hiddenAfter` shows as a grey, last-known 100% with no reset; it never acts
    and never sets `full`.
  Callers without dated fulls (cl_audit) are unchanged.
- **Not taken in this stage** (the reader's rules, where cl_quick still differs): a rate-limit event's `used × 100` clamped
  to 0…100; `get_usage`'s `locked_reason` as a refusal; the refusal lift (cl_quick lifts only when every window given is
  below 100, the kit when the refusing window has room).
- **One claude finder** (Runs): `ClaudeFinder.find` (the usual places, the login shell, Volta, nvm, npm's prefix, the
  desktop app's own Mach-O copy last; `quick`: files only), every look a `Lookup` closure; `version(of:)`.
- **One environment allow-list for a claude run** (Runs): `ClaudeEnvironment.make` (who and where the user is, the
  language, proxies and certificates, a company's certificate store and client certificate (`CLAUDE_CODE_CERT_STORE`,
  `CLAUDE_CODE_CLIENT_CERT`, `CLAUDE_CODE_CLIENT_KEY`, `CLAUDE_CODE_CLIENT_KEY_PASSPHRASE`); the folder; claude's own folder
  first on PATH, absolute entries only (`ClaudeEnvironment.path`); non-essential traffic off; `traceless` when asked).
  **Behaviour change for renew and sign-out:** `AuthFolder.environment` is now that allow-list (was a deny-list), so they
  no longer pass on anything else of the caller's environment (`NODE_OPTIONS`, a model override, telemetry export, cloud
  credentials are dropped), and get the non-essential traffic off.
- **The short ask** (Runs): `ClaudeAsk.ask`, claude with nothing kept or loaded and always traceless, the `initialize` and
  `get_usage` control requests, never a model message, a timeout, then stopped; the account as `initialize` says it (an
  answer with neither models nor an account is ignored) and the two windows. Run so far against stand-in `claude` scripts;
  its run against a real `claude` comes with cl_quick's move onto it (stage 6).
- **AccountKey with its address.** `AccountKey.identity(email:)` and `match(_:email:)`: an id key with the address the app
  saved beside it (from cl_quick's own helper).
- **Checks:** the core suite gains `heldBack`, the week-only rule and a dated full past the hour; the runs suite gains the
  finder, the allow-list and the short ask against stand-in `claude` scripts; the auth suite the allow-list's use and the
  key's address.

## 26.11.4

The account rule, one for both apps (stage 1 of the platform concept, `docs/design/platform-concept.html`; no app changes
yet).

- **One seat comparison.** ProfileCore's `AccountIdentity.compare` (`SeatMatch`: `seat`, `seatNotKnown`, `different`) with
  the organisation's name beside its id; ClaudeAuth's `SignedInAccount.match` asks it. ProfileCore's `matches` (`.seat`)
  answers as before. In ClaudeAuth, the same account id with an organisation on one side only is now `seatNotKnown` (was
  another account), and the same address with no organisation on either side is the same seat (was address only).
- **Claude Code's account, settled (D1–D5).** `FolderSignIn.answer`: signed in by an id or an address (`isSignedIn`); a new
  `seatNotKnown` verdict when only one side names an organisation (nothing taken from the record); a verified word over the
  record, and `numbersBelongTo`, the account the verified source's numbers belong to, never the record's when they differ.
- **ProcessTrail**, a running claude's trail (from cl_quick's `AccountTrail`): `FolderSignIn.answer(record:trail:)` keeps the
  launch organisation id across a rename and trusts a silent process only while the record names the seat it started on;
  `Authenticator.signIn(trail:)`.
- **FolderRecordReader**, the one `.claude.json` reader: named fields only, bounded, parsed again only when the stamp moved;
  `generation` counts each time the record names someone else (another account or seat, a sign-in, a sign-out), so every
  caller sees every change. `AuthTools.reader` puts `Authenticator.record()` on it, and `SignInChangeWatch.look(_:folder:)`
  reads through it.
- **AccountKey**, the saved key (account id, organisation): an `email:` placeholder upgraded to the id in place, a `name:`
  placeholder to the organisation's id of the same seat; a key whose seat isn't known gets an organisation only when the
  caller says the numbers' own source named it (`seatOfTheNumbers`), never moved onto another account or seat; a text form
  for larger keys.
- **The owner rule follows the names.** `AccountIdentity.addressOnly` needs no organisation name either, so a running
  claude's word (it names its organisation by name) never takes the other seat on its address by the address alone.
- **ClaudeSignIn** judges a `seatNotKnown` answer as it judged the loose verified one before, except when the account
  wanted names its organisation: then the sign-in is unverified (which seat it landed on isn't known).
- **A seat may belong to several profiles.** ProfileCore's `StandbyTidy` tidies within one profile, by seat (account id
  and organisation): only the same seat twice in one profile and the profile's own account in use go, so a seat in use in
  one profile can stand by in another, and a personal plan and a Team seat on one account id are two entries (was one entry
  per account id, and another profile's account in use was dropped). An entry whose organisation isn't known joins the
  account's one seat there, or its record's, adding only a newer last use; the account in use with no organisation known
  never takes a known seat of its id. `StandbyTidy.merge(_:into:inUse:)` joins entries to a list as the tidy keeps it (a
  caller adding entries uses it); `StandbyTidy.key` is per seat.
- **Source breaks** (no app calls these yet):
  - `FolderSignIn.Verdict` has a new case, `seatNotKnown`: a `switch` over it needs the case.
  - `SignedInAccount.Match` is ProfileCore's `SeatMatch`: `.address` is gone, `.seatNotKnown` takes its place.
  - `SignedInAccount.matches` is renamed `maybeSame` (it is "not `.different`", looser than ProfileCore's `matches`), and
    answers yes in two more places: the same account id with an organisation on one side only, and the same address with
    no organisation on either side.
  - ProfileCore's `AccountIdentity.matches`, `sameAccount` and `addressOnly` answer differently only for identities that
    carry an organisation name (none did before): an address alone against a named organisation is a seat not known.
- **Checks:** the auth suite gains one case per disagreement (D1–D5), the risks (a sign-in under a running claude, personal
  plus Team on one address, a one-sided organisation, a renamed organisation, a silent process with the record changed), the
  saved key, the folder reader (its generation, shared by the watch and the authenticator), and a lint that ClaudeAuth
  declares nothing named plainly "in use" (types, functions, properties, enum cases, extension members; ClaudeAuth only);
  the core suite gains the one seat comparison and headline cases with organisation names; the claudesignin suite gains a
  seat not known against a seat wanted (unverified) and against an address wanted (signed in).
- **docs/design/**: the platform concept page.

And the status record and the face, into ProfileCore:

- **The status record moves into ProfileCore.** `StatusRecord`, `ResolvedAccount` and `StatusCodec` (with the drawable
  clamp) are cl_audit's status record as it writes it, so every app reads one shape. `StatusAges` gives its age formula,
  and `ProfileDisplay.of` turns a record into the one display value.
- **The account answer's line is a fact, not a sentence.** `ResolvedAccount` gains `codeUsageLine` and `splitLine`
  (optional, left out when empty: older records decode) and `usageOnPrefix`; the app builds the sentence when it shows it,
  so no record holds an address as text. `StatusCodec.drawable` turns an older record's stored "Usage: Claude Code on …"
  into the fact, so the address never reaches a display value's note, and `ProfileDisplay.of` takes the app's builder for
  the line (`lineText:`, the record's own `line` by default).
- **A profile's small picture, as data.** `StatusFace.of` gives the numbers, grey, the other-account warning, the full
  limit, the elapsed shares and the window mark from a display value and a `ProfileLook` (a plain value with its own
  defaults), so every picture of a profile follows the same rules. How it looks stays the app's.
- **Checks:** the core suite gains the codec, the ages, the look's defaults and the picture in each state.
- Additive: nothing that was in ProfileCore changes.

## 26.11.3

- **AddressPrivacy joins** (`Privacy/`, from cl_quick's `Shared/AddressPrivacy/` at 190fa1b): an account address on screen
  is one fixed stand-in or the words "hidden address", never the real address blurred or masked, in views, labels and plain
  text, revealed only on purpose; the setting is a value the app passes in. Its own static library, apart from the layers
  (Apple's UI frameworks, no module of ours): `kit_build_privacy` and `kit_privacy_link` in `scripts/modules.sh`, and the
  `addressprivacy` suite with its lint.

## 26.11.2

ClaudeSignIn as cl_quick last had it (cl_quick 0568102), with its checks.

- **A late script is ended.** A sign-in stopped while Terminal was still starting its window ends the script once it shows,
  its login with it, for at least 5 s after the end (also after a restart, at quit, and when the window never opened).
- **Each run has its own files:** `sign-in-<run>.pid`, `.status` and `.declined`, so a late script never writes into the
  next sign-in's; a start ends other runs' scripts by their files and waits for a pending one's login.
- **Checks:** the claudesignin suite gains the late-start, late-restart and late-quit cases (150 checks).

## 26.11.1

The first release: cl_audit's `Core/`, `Run/` and `Auth/` move here with their history, exactly as in cl_audit
26.11.79 (7444e6f), with the shared sign-in it took from cl_quick.

- **ProfileCore** (`Core/`), **Runs** (`Run/`) and **ClaudeAuth** (`Auth/`) as they were in cl_audit, including
  `Run/ProcessTable.swift`, `Auth/StoredSignIn.swift` and **ClaudeSignIn** (`Auth/ClaudeSignIn.swift`), the sign-in in a
  Terminal window shared by both apps.
- **The Keychain is optional.** ClaudeAuth reads a stored sign-in only through `StoredSignInReader`; `Auth/Keychain.swift`
  is the one file that reads the Keychain, and an app can build without it.
- **Build:** `scripts/build.sh` (`--no-keychain`) and `scripts/modules.sh`, the build recipe apps source from their vendored
  copy: static libraries in layers, Swift 5 language mode, macOS 13.
- **Checks:** the core, runs, auth and claudesignin suites from cl_audit, and a new `nokeychain` suite (ClaudeAuth builds
  without `Auth/Keychain.swift` and names no Security API), all through `Checks/run.sh`, on every pull request and push in CI.
