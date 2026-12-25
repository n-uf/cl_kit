# ProfileCore

The rules any app reading Claude Code's accounts and usage needs, in one Swift module: Foundation only, no app's paths,
files, wording or global state, every input a parameter (`now`, a calendar, thresholds, the data). It is built
first (`scripts/modules.sh`) as a static library; cl_audit's app, widget and checks and cl_quick import it from their
vendored copy of cl_kit. `Sources/…` paths below are cl_audit's.

| File | What it holds |
| --- | --- |
| `Identity.swift` | `Seat` and `SeatID` with their exact `same` (change detection and saved keys), `SeatID.sameIgnoringCase` where cl_audit already ignored case, the loose comparison `AccountID` (case doesn't count, no organisation = empty); `AccountIdentity` for an account known by address and organisation only, with where it came from (`verified` by the running process, or `guessed` from a file); the kit's one seat comparison `AccountIdentity.compare` (`SeatMatch`: `seat`, `seatNotKnown` when an organisation only one side names, `different`; the organisation by its id, else its name in any case; `matches` is `.seat`, and ClaudeAuth's `SignedInAccount.match` asks it too); the one owner rule `AccountIdentity.sameAccount` (`matches`, with one side known by its address only matched by the address; `Seat.sameAccount`, `StandbyAccount.identity`, `withoutOrganization` for a source that names no organisation) |
| `Standby.swift` | `StandbyAccount` (read with every date and the week kept in a sane range; `knownFull`, `identity`) and `StandbyTidy` (`merge`: entries joined to a list, or a whole list tidied by merging nothing into it; `key`): one entry per seat, never the profile's account in use |
| `Limits.swift` | `Usage`, `Refusal` (`until`, `at`, `on`), `Freshness` (thresholds are parameters; `Freshness.current`, the one "reset passed" rule: no percent and no reset once a limit's reset has passed), `ScopedLimit`, `FullLimit` (data only: which limit, its reset, the other full one), `AtLimit` (`isFull`, `holding`, `blocker`, `heldBack`: the full limit or else a standing refusal, its window by what the numbers leave, and `full` in two modes), `HeldBack`, the week-only rule `Usage.hasFiveHour` (in its exact form, from the raw numbers: the 5-hour row hides only for an account with a week and never a 5-hour number), `Credits` |
| `Headline.swift` | `Headline`: whose numbers a profile's headline may show, and how. `Headline.of(owner, signedIn:, readAt:, now:, ages:)` takes `Owner` (the account in use, the sign-in's, the reading's and the label's as `AccountIdentity`, or a resolver's own `differs`; another profile has the account; stale; unconfirmed) and `Ages` (`freshFor`, `hiddenAfter`, `datedFullStays`) and answers `Answer` (`otherReading`, `split`, `unconfirmed`, `signedIn`, `age`; `numbers(split:)`, `plan(split:)`, `readTime`, `acts`, and `limit(_:resets:readAt:split:now:)` for each limit). `Headline.split`, `otherReading` and `age` are its parts |
| `Display.swift` | `ProfileDisplay`: the one "what to show" value per profile, `ProfileDisplay.make(answer, read:, sign:, otherAccount:, inUse:, clash:, note:, splitTo:, ages:, now:)` from the headline's answer and what the caller read. It carries `usage` (each limit as the answer lets it show) or `none` (why: `notRead`, `expired`, `signedOut`, `otherReading`, `split`, `hidden`), `readAt`, `tier` (`fresh`, `lastKnown`, `stale`: grey past `Ages.greyAfter`, else, or when it is below `freshFor`, as soon as last known), `full` (only numbers that act; `full(now:)` drops it once its reset passes, for drawing), `lamp`, `key` (`logIn`, `logInCode(to:)`), `line` (`unconfirmed`, `split`, the caller's `given`), `clash` (the other profile's id and name), `split`, `sign`, `otherAccount`; `grey`, `level(_:)`, `needsLogin`. No words: each app says it |
| `TimeWords.swift` | `TimeWords` (`when`, `back`, `countdown`, with a calendar parameter; always written in the Gregorian calendar, only the time zone is the caller's) and `Level`, the one colour level |
| `Pace.swift` | `Pace`: how far through its window a limit is against how much of it is used (see Pace below) |
| `Exact.swift` | `ExactDecimal`: a decimal number of any length kept as it was written, compared by value, saved as text (a JSON number is refused: it may have been rounded already). `approximate` is a Double for drawing only |
| `Surface.swift` | `SurfaceSnapshot`: what a surface with no usage engine draws (a widget, an icon's badge), worked out by agent-usage-model; `degraded(at:)` ages it (see below) |
| `FreshnessPolicy.swift` | `FreshnessPolicy`: how old a limit's number may be, one ladder for every app (see below) |
| `PrimaryLimits.swift` | `PrimaryLimits.project`: the 5-hour and the weekly limit a surface with two places shows, out of any number of groups (see below) |
| `ClaudeCode.swift` | `ClaudeCodeFolder` and `ClaudeCodeAccount`, the plain values ClaudeAuth calls `AuthFolder` and `SignedInAccount`, and `ClaudeCodeRecords`, who a folder's record names: what AgentUsageExchange takes without knowing ClaudeAuth. They read nothing |
| `Feed.swift` | `Feed`: one live value for a screen, on the main actor, telling its watchers only when it changed; an `ObservableObject` where there is Combine |
| `Rules.swift` | the limit rules this module's own values use; not public |

**The usage rules are agent-usage-model's from 2.0 on.** `Freshness` (its 60 s of clock skew too), `AtLimit`, `Pace` and
`Credits.parse` are deprecated: they answer as before for one release, while the apps move to the numbers the model gives already
worked out, and then go. What they say below holds until then.

## A snapshot, aged (`SurfaceSnapshot.degraded(at:)`)

A widget draws a snapshot long after it was made, so it asks `saved.degraded(at: now)` first. It is agent-usage-model's rule for the
same record at a later time, and it only takes away:

- an observation more than 5 seconds ahead of this clock, or a limit whose reset has passed (its own instant included), is
  cleared: the meter keeps its name and its place, and has no number (`isCleared`);
- a value is fresh while it is younger than `maxAge`, else stale: its number stays, but it says no level and no pace and holds
  nothing back.

Always ask the snapshot as it was saved. Asked of an answer of its own it can only take more away, which is also why the order of
the looks doesn't matter (Tests/ProfileCoreTests holds all of this as properties).

## How old a number may be (`FreshnessPolicy.standard`)

`stage(usedPercent:resetsAt:observedAt:now:)` answers for one limit:

| Read | Stage |
| --- | --- |
| under 15 minutes ago | `fresh` |
| 15 minutes ago, and under 30 | `aging`: it counts, with a cue |
| 30 minutes ago or more | `stale`: the last known number only |
| at any age, when it is full (100% rounded) and its reset is known and ahead | `held`: it counts until the reset |
| more than 5 seconds ahead of this clock, never, or before a reset that has passed (its own instant included) | nil: nothing to show |

A full limit whose reset nobody knows ages like any other.

## Two limits out of many (`PrimaryLimits.project`)

A product may have a 5-hour and a weekly limit for each group of models. A surface with two places shows, by default
(`worstAcrossVisibleGroups`), the worst of each window by itself over the groups that aren't hidden, so the two may be of different
groups. Worst is: running before idle, then the higher share, then the sooner reset, then the group's id. A limit past its reset
comes last and has no number. `.pinned(group:)` shows that group's own two and leaves a place it has no limit for empty; a pinned
group that is hidden or gone falls back to the default. Groups are opaque ids. Leave out a limit of a single model.

Since 26.11.11 the core holds no sign-in at all: a stored sign-in is ClaudeAuth's (Auth/StoredSignIn.swift), and
reading a stored item's text is cl_audit's own.

Since 26.11.10 the core holds only what both apps use. What only one of them used moved into that app:
- **To cl_audit:** the reader (`ReaderMachine`, and `ReadingRules`, `UsageAnswer`, `FetchState`, `SignInRead`), its status
  record (`StatusRecord`, `ResolvedAccount`, `StatusCodec`, `StatusAges`, `ProfileDisplay.of(record…)`), `ProfileLook`
  and `StatusFace`, `UsageParser`, and `AccountBook`, `AccountNote`, `StandbyHolder` and `StandbyTidy.apply` (over
  `merge`).
- **Deleted:** the unused `RateLimitEvent`, `LimitMessage` and `ReadingRules.clQuick`. cl_quick has its own `AccountBook`.

What stays in each app: its screens, colours and words (cl_audit's names and times for a full limit, `FullLimit.id`/
`name`/`other`/`countdown`/`back`/`both`, in `Widget/WidgetViews.swift` so the widget shares them, and `title`; the Dock
icon's countdown face `TileCountdown`/`TimeWords.tile`; `Credits.line`; `AccountBook.switchWords`; `AccountNote.words`;
the usage source's name), reading files and the Keychain, and its own records. cl_audit's status record
(status/<profile>.json) is one of those: its JSON shape, its one codec and where the file is stay in the app
(`Sources/StatusRecord.swift`: `IconStatus`, `ResolvedAccount`, `StatusCodec`, which the widget compiles too); the record
asks `Headline` what may show (`IconStatus.headline`, `shown`), and the app adds its lines (the split's, "account not
confirmed"). The menu bar icon, the Dock icon and its panel draw `ProfileDisplay` only, through `Sources/ProfileShow.swift`
(it makes the value from the record and says it in cl_audit's words); the other screens move onto it in steps 3b to 3d.

Keys that are data, not wording, stay here: `ScopedLimit.key` ("mfable") is kept in saved alert marks, so it must not
change with an app's words.

Default clocks: every `now` is a parameter; where it defaults to `Date()` (and `StandbyAccount.init`'s `addedAt`, and
its decoder when no clock is in `userInfo[StandbyAccount.now]`), a caller that needs a fixed time passes one.

The rule for an account remembered by its address only (no seat yet): it is listed and can be picked by hand, but no
app's pick ever names it: whether it has room isn't known, and switching to it moves nothing.

## Pace

`Pace` is the one pace rule of both apps (no colours, no views; `now` is a parameter). `Pace.elapsed(resets, window, now:)`
is the share, 0…100, of a window that has gone (the window's length minus the time left to the reset, clamped; nil with no
reset, and with a window of 0 or less or one that isn't finite), with `Pace.fiveHourWindow` (5 h) and
`Pace.weeklyWindow` (7 days). `Pace.verdict(used:elapsed:)` is `ahead` (used minus gone over +10), `spare` (under −10) or
`onPace` (exactly ±10 too), `Verdict.words` "ahead of pace", "room to spare", "on pace". `Pace.shown(used:elapsed:stale:)` is the verdict only when a chip shows: a reset known, a fresh number, at least 1%
of the window gone, used (rounded) under 100. `Pace.gone` ("31% of the window gone", rounded to a whole percent) and
`Pace.spoken(used:elapsed:stale:)` (that, plus ", " and the verdict's words where the chip shows; nil without a reset or
for an old number) are the spoken form; `gone` holds its share to 0…100 and says 0 for one that isn't finite.

Difference from cl_audit today: its VoiceOver text (`Sources/PanelDesigns.swift`, `spoken`) leaves out the "of the window
gone" words when the limit is full; `Pace.spoken` says them (a full limit shows no chip, so only the share is spoken). So
cl_audit's VoiceOver text for a full limit changes when it adopts the kit, and that is intended.

## Differences from cl_quick

Where cl_quick does it another way on purpose, the core leaves room for both; cl_audit's visible output doesn't change
in step 1, nor in step 2 beyond the widget now following the headline exactly.

- **Identity without an id.** cl_quick knows the account from the running claude process (`initialize.account`: address
  and organisation, no account id) and treats a folder's `.claude.json` as a guess. `AccountIdentity` matches by ids when
  both sides have one, else by address and organisation, and carries `source` (`verified` / `guessed`). Every owner
  check in cl_audit compares by `sameAccount` (below, the one owner rule).
- **The headline's identity rule (settled in step 2).** `Headline` compares accounts with `AccountIdentity.matches` only:
  the ids decide whenever both sides have one (in their normal form, `AccountID`; cl_audit's record already writes its
  ids in lower case, so for its records that is the exact id), else address (any case) and organisation. cl_quick passes
  its process identity (`verified`, no id) for the sign-in and the reading. cl_audit's resolver compares the account in
  use with Claude Code's when the agent reads (address first, as it always has) and writes the answer into the record;
  the headline takes that as `Owner.differs`, and it uses `matches` itself for the label against the reading.
  `Seat.same` and `SeatID.same` keep their exact behaviour for their callers.
- **The split's numbers (26.11.8, opt-in).** By default the split shows no numbers (they are another account's than the
  one in use). A caller that names the numbers' own account beside them (cl_audit's "<address> · Terminal") sets
  `Headline.Ages.splitShowsNumbersOwner` (cl_audit's `StatusAges.of(pollMinutes:splitShowsNumbersOwner:)`): the split is still said,
  and the numbers, plan, level, grey, full and what holds the profile back show by the rules for the numbers' own
  account. A record's `clash` (an older build's) is decoded only and never hides the split. cl_quick has no split.
- **Full in two modes, and the age tiers.** cl_quick acts on a full limit only from fresh numbers (under 5 minutes) and
  shows an older, dated full grey as "last known" until its reset. `AtLimit.full(_:resets:readAt:mode:)` has both
  (`.acts(freshFor:)`, `.display`), and the headline's `Ages` carries the tiers as parameters:
  - cl_quick: `freshFor` 5 minutes, `hiddenAfter` an hour, `datedFullStays` on (5 to 60 minutes grey "last known";
    `greyAfter` none, so `ProfileDisplay` greys as soon as numbers are last known). Since 26.11.5, for callers that keep
    dated fulls only: a dateless 100% between 5 and 60 minutes shows as a grey last-known 100% with no reset (never acting,
    never `full`); past the hour only a dated full limit still shows, grey, until its reset however old the reading
    (`Headline.Answer.datedFullOnly`, followed by `Answer.limit`, `ProfileDisplay.make` and cl_audit's `StatusRecord.shown`, so
    `usage` is then that limit only and `none` nil), and `ProfileDisplay.heldBack` keeps a refusal with a known end the same
    way. `ProfileDisplay.hasFiveHour` is the week-only rule (`Usage.hasFiveHour`, cl_quick's exact form) from the raw read;
    `AtLimit.heldBack` takes cl_quick's refusal window (the one the numbers leave; `any` when both are known; the refusal's
    own only when neither is). Not taken yet (the reader's rules): a rate-limit event's `used × 100` clamped to 0…100,
    `get_usage`'s `locked_reason` as a refusal, and the refusal lift (cl_quick: every window given below 100; the kit: the
    refusing window has room);
  - cl_audit (`StatusAges` in `Sources/StatusRecord.swift`, one formula for `Store.ages` and the widget): `freshFor` the
    profile's read interval (5 minutes at least) plus a minute, so 6 minutes by default; `greyAfter` three read intervals,
    30 minutes at least (the Dock icon's old rule; since step 3a the menu bar greys by it too, and the dashboard card
    moves onto it in 3b); `hiddenAfter` none (old numbers are never hidden, only grey); `datedFullStays` off (a last-known
    full limit is left out).
  cl_audit's other screens keep `holding`/`blocker` (full while the reset is ahead or unknown) on what the headline left.
- **Freshness of a status line file.** `Freshness.isFresh` takes the window; cl_audit keeps its 15 minutes for a status
  line file.
- **Picks.** Each app's own: cl_quick's switch offer names the standby account seen most recently (no numbers), and
  cl_audit's `AccountBook.best` (its own since 26.11.10) the least used with room.
- **Standby shows no usage.** Both: a standby account shows no numbers at all.
- **Shared as they are.** The level (green, amber from 50, red from 80, crimson from 95), `TimeWords.countdown` ("19m",
  "1h 42m", "2d 19h", "16 days"), and "back at 15:28" / "back Thu 09:00".
- **Standby is never read.** A standby account's numbers are never read and show nowhere; the headline is only ever
  asked about the account in use.
- **One Claude Code folder per profile.** A profile has exactly one Claude Code folder, and a new profile gets a new one;
  every account of the profile, the one in use and each standby, shares that folder. No hidden, per-account or helper
  folder is ever made (they would drift apart from the profile's own), so only the account signed in to the folder can be
  read, which is why standby is never read.
- **The one owner rule (settled in step 7).** Every "is this the same account / whose account is it" check compares by
  `AccountIdentity.sameAccount`: `matches` (the ids in any case when both have one, never the address then; else the
  address, any case, and the organisation, nil and "" one), except that one side known by its address only (no id, no
  organisation: an address typed, a standby entry remembered by its address, the address a reading was for) is matched
  by the address, as cl_quick's placeholder rule. In cl_audit: New profile's owner rule (`FolderRules.seatOwner`, step
  6), the folder's own following (`noteAccounts`, its standby entries, `seatTaken`, `AccountEntry.has`), the reader's
  `belongs`, the resolver (another profile's account in use, the app's account among the profile's, `differs`, a switch
  waiting for the app) and the lists' `isActive`/`isCodeRow`. A status record and the Claude app's config.json name no
  organisation, so a seat compared with them leaves its own out (`withoutOrganization`): an organisation not known isn't
  "none". The resolver keeps its order (the numbers' own address first, as the reading names it, then the ids), which
  is the address-only rule for a reading known by its address. `Seat("ABC", nil)` and `Seat("abc", "")` are one account
  now; no saved data changes. `Seat.same` and `SeatID.same` stay exact for what isn't an owner check: change detection
  (a profile's seat changed, the sign-in changed since asked) and a switch's receipts and keys. The found accounts
  (`AccountList.adding`) stay one entry per account id in any organisation, on purpose. `StandbyTidy` keeps one entry per
  seat (account id and organisation) within each profile, and drops only the profile's own account in use: a seat may
  belong to several profiles, in use in one and standing by in another (decided 2026-11-22). An entry whose organisation
  isn't known joins the account's one seat in that profile, or the one its record names; the profile's own account in
  use with no organisation known drops only its id's entries with none either, never a known seat of its id. A joining
  entry whose organisation isn't known adds only a newer last use; the known seat's plan and week stay. A caller that
  adds entries to a profile's list (the default-profile move) uses `StandbyTidy.merge(_:into:inUse:)`, so the next tidy
  changes nothing; `StandbyTidy.key` is per seat. `Headline` keeps
  `matches`, deliberately: the two differ only for an identity known by its address only (no id, nil organisation)
  against one with an organisation. `sameAccount` lets the address decide (a typed address, a standby entry remembered
  by its address, is that seat's account); `matches` also asks the organisation, so nil against a seat's organisation is
  another account. cl_audit's headline identities carry no organisation (the record names none), so for cl_audit the two
  agree; cl_quick's process identity has one, and there `matches` keeps an address-only label or reading apart from
  numbers of another organisation, which the headline must never show as the profile's.
- **Reading usage.** Each app's own since 26.11.10. cl_audit's reader (`ReaderMachine`, `ReadingRules`) moved into
  cl_audit, and cl_quick reads usage from its running claude. A refusal (`Refusal`: `until`, `at`, `on`) stays here: the
  week-only rule and the display take one.
