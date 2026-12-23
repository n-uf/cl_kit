# ClaudeAuth

The Claude Code sign-in of a profile's ONE folder, in one Swift module. It answers one question: which account is this
folder signed in to, and is that verified or guessed. Around it: the folder's Keychain item names (never read here: an
app that reads the item passes its own `StoredSignInReader`), the watch for a changed sign-in, Claude Code's own
sign-in, renew and sign-out on the folder, where a switch of account stands (`AccountSwitcher`), and its week reset
(`WeekReset`: whether to offer it, and the Terminal script that runs it). No network, no Keychain, no token.

The settings writer (`ClaudeSettings`) and Waiting on you (`Waiting`, `Waiting.Ask`) are their own module since 2.0:
[ClaudeHooks](../Hooks/README.md). An app that uses them adds `import ClaudeHooks`.

It sits beside ProfileCore (`Core/`), above it: it imports ProfileCore (`AccountID`, `AccountIdentity`, the usage types), and
ProfileCore never imports it (ProfileCore stays Foundation-only, with no Keychain and no processes). It is built
as a static library after ProfileCore and Runs (`scripts/modules.sh`, or `Package.swift`); cl_audit's app and cl_quick link it
(cl_audit's widget doesn't), each from its vendored copy of cl_kit.

Since 26.11.10 it holds only what both apps use. cl_audit took the Keychain read (`KeychainSignIn`, its reader) and
finding accounts on this Mac (`FoundAccount`, `FoundAccounts`, `AccountSources`, the desktop app's sessions and the
transcripts); cl_quick took `AccountKey` and the process trail (`ProcessTrail`, `FolderSignIn.answer(record:trail:)`,
`Authenticator.signIn(trail:)`). `RecordFile.read` and `SignedInAccount.filled(from:)` are public for them.

| File | What it holds |
| --- | --- |
| `Folder.swift` | `AuthFolder`: the folder's path, default or not (`~/.claude` however spelled), its record (`.claude.json`), its Keychain item names (`Claude Code-credentials`, or `-` and 8 hex of the path's SHA-256), the environment a `claude` run on it gets (no key or other provider; `CLAUDE_CONFIG_DIR` set, or unset for the default folder), and `isReady` (there as a plain folder; never made) |
| `Identity.swift` | `SignedInAccount` from each source (`record`: guessed; `process`, a running claude's `initialize` account, and `server`, Anthropic's reply about the sign-in: verified), `match` (ProfileCore's one seat comparison), `filled(from:)` (a verified word with the record's ids on its seat), and `FolderSignIn.answer`, Claude Code's account on the folder: `verified`, `seatNotKnown`, `guessed`, `differs` or `none`, and `numbersBelongTo`, whose the verified source's numbers are |
| `RecordReader.swift` | `FolderRecordReader`: the one `.claude.json` reader (oauthAccount's named fields only, bounded, parsed again only when the stamp moved, `generation` counting each change for every caller); `AuthTools.reader` and `SignInChangeWatch.look(_:folder:)` read through it; an instance the app owns |
| `StoredSignIn.swift` | `StoredSignInReader`: the one door to a stored sign-in, and `Login`, what it returns: `signedIn(SignInMetadata)`, `notFound`, `denied`, `unreadable`. `SignInMetadata` is `keyHash8` (the first 8 hex characters of the key's SHA-256, `AuthFolder.sha8`; anything else is refused), `expiresAt` and `plan`: what tells that a sign-in changed or ran out, and never the key. ClaudeAuth names no store and reads none |
| `Switcher.swift` | `AccountSwitcher`: where a switch of a profile's account stands, as one value (below) |
| `WeekReset.swift` | `WeekReset`, Claude's week reset through Claude Code itself (the kit reads, counts and claims nothing). The gate: the folder record's cached features (`cachedGrowthBookFeatures ?? cachedFeatureFlags`, named keys only, read as cl_quick's gate read it: links on the way resolved, O_NONBLOCK | O_NOFOLLOW, fstat a regular file), offered when `tengu_cedar_ember` is on, `tengu_nifty_lemur` isn't, and the chosen object's stamp is under 24 h old, at most 5 min ahead and newer than the app's last sign-in, passed in as `notBefore` and never kept here (`flags`, `on`, `offered`, and `Gate`, read again only when the opened file's mtime, size or inode changes). The threshold: the week reading 95% or more (rounded, as it shows), or the week (or a window not said) holding the account back, never a 5-hour-only full; from a display value never without numbers, signed out or with a sign-in to fix (`wanted`). The command `claude "/limit-reset weekly"` (`command`, `arguments`) and its Terminal script (`scriptLines`, `writeScript`: home, the provider variables unset, CLAUDE_CONFIG_DIR set and the folder checked again, a link however spelled refused, or unset for the default folder, then an end mark; every value quoted) |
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
- **No token, by construction.** No type here can carry one: a reader hands over `SignInMetadata`, and the app that needs the
  key itself keeps it in the module that reads it. The nokeychain suite looks for a token's case, property or parameter in
  every module's source and for `Login.token` among the symbols. Nothing is printed or logged (the auth suite's lint).
- **Never another account's sign-in renewed in a profile's name.** `renew(expecting:)` runs only while the folder's
  record names that account (not another one, not nobody, not a record that can't be read).
- **Nothing sent elsewhere.** A `claude` run here never gets a key, a token, another provider, a base URL or extra
  headers from the shell (`AuthFolder.providerVariables`).

## A switch of account (`AccountSwitcher`)

A value an app keeps where its state is (on the main actor, say). It opens nothing and has no clock: the app begins a switch,
starts a `ClaudeSignIn` for `goal.wanted`, and hands back what that says, each time with the ticket the switch was begun with.

```swift
let ticket = switcher.begin(.init(profile: p.id, kind: .to(account), from: now))
signIn.start(onState: { state in switcher.moved(to: state, ticket) },
             onEnd: { outcome in if let result = switcher.finish(outcome, ticket) { show(result) } })
```

- **A late word changes nothing.** Every switch has its own `generation`; what comes with another ticket than the switch under
  way (a sign-in stopped, replaced or timed out that answers later) is not heard: `moved` is false, `finish` nil, the value
  the same as before.
- **One at a time**, as there is one sign-in window per app: beginning another ends the earlier as `replaced`.
- **What it came to** (`Result`): `reached`, `added` or `sameAccount` for an add, `wrongAccount`, `unverified` (also an add on the
  same account whose seat isn't known), `declined`, `timedOut`, `stopped`, `replaced`, `failed`. It stays in `ended[profile]`
  until it is dismissed or the profile begins again. The words are the app's.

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

## cl_quick fit

cl_quick never reads the Keychain: it knows the account from the running claude's `initialize` answer (`email`,
`organization` name: verified) and treats the folder's `.claude.json` as a guess. It passes no `StoredSignInReader`; its
`ClaudeSignIn.Confirm` is a short claude's `initialize` account. `SignedInAccount.process(_:)` takes the `initialize`
account, `FolderRecordReader` replaces its `FolderFiles`, its trail and keys are its own (`ProcessTrail`, `AccountKey`),
its sign-in script is `SignInScript.lines(..., removesItself: true)` with its own marker, and renew and sign-out are
there when it wants them. cl_audit adds its own Keychain reader and Anthropic's reply (`server`) as its verified word.
