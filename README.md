# cl_kit

> [!CAUTION]
> ## Not yet stable
>
> **cl_kit is young and still changing. Its types and functions are not final, and any release may change them.**
>
> Version numbers are dates (YY.M.R), not semantic versions. Read the [CHANGELOG](CHANGELOG.md) before moving an app to a
> newer tag.

The Swift modules shared by [cl_audit](https://github.com/n-uf/cl_audit) and [cl_quick](https://github.com/n-uf/cl_quick):
the rules for reading Claude Code's accounts and usage, the one way to run a program, one folder's Claude Code sign-in,
and an account address hidden on screen. Source only: each app copies a tagged release into its own repository, builds it in with `swiftc` and ships it in
its own release. Nothing here is a product of its own, and no prebuilt binaries are published.

The kit holds only what both apps need (with small, necessary exceptions); what only one app uses lives in that app
(since 26.11.10, see the CHANGELOG).

| Folder | Module | What it holds | Imports |
| --- | --- | --- | --- |
| [`Core/`](Core/README.md) | ProfileCore | the account and usage values: ids, standby accounts, limits, headlines, what to show, times, exact amounts, how old a number may be, the two limits a small surface shows, the snapshot a widget draws, a screen's live value. For app extensions; builds on Linux | Foundation (Combine where there is one) |
| [`SafeFS/`](SafeFS/README.md) | SafeFS | files written whole and never through a link, clones, the shared temporary folder, sizes that count shared blocks once, a watch by the kernel. For app extensions; builds on Linux | Foundation, os |
| [`Run/`](Run/README.md) | Runs | the one runner (timeout, SIGTERM, a grace, SIGKILL; output read while it runs), a program kept running and heard as a stream of events, the cleaned environment of a `claude` run, the short ask (deprecated), the process table, a watch on processes ending | Foundation, os |
| [`Net/`](Net/README.md) | SafeNet | HTTPS-only, ephemeral, size-capped network requests with explicit redirect policies (`PublicClient`, `AuthenticatedClient`, `RedirectPolicy`) and process cache hardening (`hardenProcessCaches`) | Foundation, os, Darwin |
| [`Auth/`](Auth/README.md) | ClaudeAuth | one folder's Claude Code sign-in: Claude Code's account, verified or guessed, and whose the numbers are (the one account rule both apps ask); the one `.claude.json` reader; the watch; renew and sign-out; ClaudeSignIn, the sign-in in a Terminal window followed to its outcome; where a switch of account stands; the week reset (whether to offer it, and its Terminal script) | Foundation, os, CryptoKit, ProfileCore, Runs |
| [`Hooks/`](Hooks/README.md) | ClaudeHooks | the settings writer that adds an app's hooks to a profile's Claude Code; Waiting on you (the sessions that wait for the person, from a hook helper's log and Claude Code's status files), heard as it happens; and, apart from those, the ask piece (answering a permission prompt from an app's buttons: one PermissionRequest entry, its helper and the app's listener; only cl_quick installs it) | Foundation, os, CryptoKit, ClaudeAuth, Runs, SafeFS |
| [`Lifecycle/`](Lifecycle/README.md) | AppLifecycle | the app moved to the Trash, or only being updated; the gate its writers go through and the removal of its data after it; whether a newer release is out (it only tells); the doctor's report, redacted on its way out | Foundation, os, SafeFS, SafeNet |
| [`Privacy/`](Privacy/README.md) | AddressPrivacy | an account address on screen: the one fixed stand-in or "hidden address" in its place, never the real address blurred or masked; views, labels and plain text; the setting as a value the app passes in | Foundation, AppKit, CoreImage, Combine, SwiftUI |
| [`Exchange/`](Exchange/README.md) | AgentUsageExchange | the readings this user's programs share, through agent-usage's library: looked at, published with a proof of whose they are, asked for once for everyone, heard as they change. It can reach no sign-in | Foundation, os, CAgentUsageV2, ProfileCore, SafeFS, AppLifecycle |
| [`Direct/`](Direct/README.md) | AgentUsageDirect | reading with an app's own credential: the reader and its saved state, the one type that holds a token, the network as the app gives it, the library's rules as calls. Only cl_audit uses it | Foundation, os, CAgentUsageDirect, AgentUsageExchange and what it imports, ClaudeAuth |
| [`MenuRows/`](MenuRows/README.md) | MenuRows | one account row of a menu bar menu: the address through AddressPrivacy (sharp only with the pointer on the row, or after a click on it), the app's note under it, the tick for the account in use; no rule of its own | Foundation, AppKit, AddressPrivacy |

The layers: ProfileCore, SafeFS, Runs and SafeNet import nothing of ours; ClaudeAuth sits on ProfileCore and Runs; ClaudeHooks on
ClaudeAuth, Runs and SafeFS; AppLifecycle on SafeFS and SafeNet; AgentUsageExchange on ProfileCore, SafeFS and AppLifecycle, never on ClaudeAuth, so an app
without a Claude sign-in can use it; AgentUsageDirect on that and ClaudeAuth. They have no AppKit or SwiftUI, carry no app's paths, words or global
state, and never log. AddressPrivacy stands apart: it draws, so it uses Apple's UI frameworks, but it imports no module of ours, no
layer imports it, it names no app and never logs. MenuRows sits on top of AddressPrivacy and imports only it (and
AppKit); nothing of ours imports it, it names no app and never logs. The suites' lints and `tools/static-gates.py` hold all of
that.

Everything is compiled in the Swift 6 language mode. Shared state is behind the system's own lock
(`OSAllocatedUnfairLock`), an actor or the main actor: no `NSLock`, no `nonisolated(unsafe)`. What an app hands in as a closure
is `@Sendable` and marked `@preconcurrency`, so an app still in the Swift 5 mode compiles as before.

## agent-usage's library

AgentUsageExchange and AgentUsageDirect call the C library of [agent-usage](https://github.com/n-uf/agent-usage), which comes in three
variants. The kit holds copies of the headers (`CAgentUsageV2/`, `CAgentUsageDirect/`: 0.4.0's, never edited here) and never the library:
`swift build` needs none, as a static library is only looked at when a program is linked.

| An app that uses | links | and has |
| --- | --- | --- |
| AgentUsageExchange | `libagent_usage-mac-minimal.a` | the shared readings, of Claude alone. No direct read is in its library, its headers or its package graph |
| AgentUsageExchange | `libagent_usage-mac-providers.a` | the same calls and as little of a direct read, with Claude, Codex and Antigravity |
| AgentUsageDirect | `libagent_usage-mac-consumer.a` (alone: it has the other's calls too) | both |

The app names the variant in its own target and gives the folder on the command line, which a manifest may not:

```swift
linkerSettings: [.linkedLibrary("agent_usage-mac-minimal")]       // the app's executable target
```

```bash
swift build -Xlinker -L"<folder with the library>"
```

The two modules' own tests are programs, so they need the library as well. `AGENT_USAGE_LOCAL` names the folder that has it (a
release's assets, or `dist/` of a checkout of agent-usage); without it their tests aren't in the package and `swift test` runs the rest:

```bash
AGENT_USAGE_LOCAL=~/agent-usage/dist tools/agent-usage.sh test --parallel   # swift test, with both modules' tests in it
AGENT_USAGE_LOCAL=~/agent-usage/dist tools/agent-usage.sh link              # a program on each, linked as an app is
tools/agent-usage.sh split                                                 # the same split from the kit alone (CI)
```

Each module's tests are linked with their own variant only (`minimal`, `consumer`), so the folder must have those two; `link` also tries
`providers` when it is there. A library whose headers aren't the ones here is refused.

## No Keychain read, no token

The kit never reads the Keychain. ClaudeAuth reaches a stored sign-in only through `StoredSignInReader`, which an app
that reads one passes in (cl_audit's own Keychain reader); cl_quick passes none. And no type here can carry the key itself, but for
AgentUsageDirect's `DirectCredential`, which only cl_audit links (the gates allow it in that one file, and no other module may name it): a
reader hands over `SignInMetadata` (8 hex characters of the key's SHA-256, when it runs out, the plan). The kit holds no
session or chat reader either. The `nokeychain` suite checks all of it, on the libraries and on the source.

## Build

macOS 13 or later on Apple silicon, Xcode's Swift 6 toolchain. Two ways, the same sources:

```bash
swift build                      # the package (Package.swift): one library per module
scripts/build.sh                 # swiftc: build/lib<Module>.a and the .swiftmodule of each, as the apps build them today
```

The package has no dependency and no `unsafeFlags`. An app uses it by path, its vendored copy or a checkout of yours:

```swift
let kit = ProcessInfo.processInfo.environment["CL_KIT_LOCAL"] ?? "Vendor/cl_kit-<tag>"
// dependencies: [.package(name: "cl_kit", path: kit)]
// a target's:   [.product(name: "ProfileCore", package: "cl_kit"), …]
```

ProfileCore, SafeFS and AddressPrivacy may be linked into an app extension. The flag that proves it can't be in a manifest, so
`tools/package-mac.sh extensions` passes it, and checks that it reached the compiler.

An app's own build sources `scripts/modules.sh` from its vendored copy and calls `kit_build OUT [flags]` and
`kit_link OUT`, for AddressPrivacy `kit_build_privacy OUT [flags]` and `kit_privacy_link OUT`, and for MenuRows (after
AddressPrivacy, into the same OUT) `kit_build_menurows OUT [flags]` and `kit_menurows_link OUT`; for the two on agent-usage's library
`kit_build_exchange`, `kit_exchange_link OUT LIBRARY`, `kit_build_direct` and `kit_direct_link OUT LIBRARY` (see the file's header).

## Checks

```bash
Checks/run.sh            # all suites: core, runs, auth, waiting, ask, claudesignin, nokeychain, addressprivacy, menurows
Checks/run.sh auth       # one suite
swift test --parallel    # Tests/: what is new in 2.0, its rules as properties over random inputs
tools/static-gates.py    # the source alone, on any machine with Python 3 (nuf.yaml: a free Linux runner)
```

Each suite is compiled against its module only and runs with `HOME` at its own throwaway `Checks/.work/<suite>/home`. Nothing
reads the real Keychain, Terminal's preferences or Claude Code's folders: the suites use fakes and stand-ins (a stand-in
`claude auth login`, a stand-in Terminal) and sample addresses (`example.com`). CI (`.github/workflows/checks.yml`) builds
and runs every suite on each pull request and push to main.

## Tools for the apps

[`tools/`](tools) holds the scripts both apps share. `tools/SHA256SUMS` lists each one's hash, so a vendored copy is checked with
`cd <copy>/tools && shasum -a 256 -c SHA256SUMS`; after a change here, `static-gates.py --update-sums` writes it anew.

- `package-mac.sh`: the compiler and linker flags a manifest may not hold (`flags app|extension`), and the proof that a module may
  be linked into an app extension (`extensions`).
- `agent-usage.sh`: agent-usage's library for the two modules that call it (`split`, `link`, `test`; above).
- `ui-guard.sh` (with `swift-scan.awk`): new UI goes in an app's UI module; `--root APP --module NAME`.
- `secret-scan.py`: finds words that must never be public by their salted hashes (`--list FILE`), naming neither the
  word nor what it is. Words are added with `--add`, from standard input.
- `static-gates.py`: the kit's own gates, including the fail-closed repo-wide `secrets` scan and `Data` hashing ban.

## Use it in an app

Each app copies one tag into its repository and moves to a newer tag when it's ready:

```bash
scripts/vendor.sh v26.11.1   # in the app: copies the tag into Vendor/cl_kit-v26.11.1/ and points the build at it
```

- The copy is never edited in the app. A change is a pull request here, then a new tag, then `vendor.sh <new tag>` in each
  app that wants it.
- The app's CI runs this repository's suites on its vendored copy (`Vendor/cl_kit-<tag>/Checks/run.sh`), so what ships is
  what was checked.
- The app's release ships the modules inside it; cl_kit has no releases of its own beyond its tags.

## Versions and release

Calendar versions `YY.M.R`, tagged `vYY.M.R` (`R` restarts each month). A release is a pull request that sets `VERSION` and
adds a CHANGELOG entry; once it is merged with CI green, main is tagged `v<VERSION>`. Tags are never moved or reused.

## Licence

[PolyForm Perimeter 1.0.1](LICENSE), as cl_audit and cl_quick.
