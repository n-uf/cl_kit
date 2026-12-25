cl_kit: the Swift modules shared by cl_audit and cl_quick (ProfileCore `Core/`, SafeFS `SafeFS/`, Runs `Run/`, ClaudeAuth
`Auth/`, ClaudeHooks `Hooks/`, AppLifecycle `Lifecycle/`, AgentUsageExchange `Exchange/`, AgentUsageDirect `Direct/`, AddressPrivacy `Privacy/` apart from the layers, and MenuRows
`MenuRows/` on top of AddressPrivacy). See README.md.
- The kit holds only what both apps use; code only one app needs lives in that app (small, necessary exceptions only).

- Source only: a SwiftPM package used by path (`Package.swift`), and the same folders built with `swiftc` (scripts/modules.sh)
  until both apps have moved to the package. No Xcode project, no prebuilt binaries, no third-party package.
- Swift 6 language mode everywhere, macOS 13. Shared state is behind `OSAllocatedUnfairLock`, an actor or the main actor: no
  `NSLock`, no `nonisolated(unsafe)`. An `@unchecked Sendable` says in its comment what makes it so. Closures an app hands in are
  `@Sendable` and `@preconcurrency`.
- `Package.swift` holds no `unsafeFlags`; tools/package-mac.sh passes what a manifest can't. ProfileCore, SafeFS and
  AddressPrivacy must stay usable in an app extension, ProfileCore and SafeFS on Linux.
- Layers: ProfileCore, SafeFS and Runs import nothing of ours; ClaudeAuth imports ProfileCore and Runs; ClaudeHooks ClaudeAuth,
  Runs and SafeFS; AppLifecycle SafeFS; AgentUsageExchange ProfileCore, SafeFS and AppLifecycle, never ClaudeAuth;
  AgentUsageDirect those, ClaudeAuth and AgentUsageExchange. No AppKit or SwiftUI in them, no app's paths, words or global state, no logging.
  AddressPrivacy may use Apple's UI frameworks but imports nothing of ours, names no app, never logs, and no layer imports it.
  MenuRows imports AddressPrivacy only (and AppKit), holds no rule of its own, names no app, never logs, and nothing of ours
  imports it. The suites' lints and tools/static-gates.py hold this; keep them passing, never weaken them.
- The usage rules are agent-usage-model's. ProfileCore's calculators (`Freshness`, `AtLimit`, `Pace`, `Credits.parse`) are
  deprecated and go in the next release: add no rule there. `SurfaceSnapshot.degraded(at:)` only takes away.
  `FreshnessPolicy` and `PrimaryLimits` say what a surface shows (how old, which two), never what a number means.
- The kit never reads the Keychain: an app that does passes its own `StoredSignInReader` (cl_audit's Keychain reader is
  its own). `Auth/Folder.swift` only names the item. No type here carries a token or a key: `SignInMetadata` has 8 hex
  characters of its hash. The one exception is `DirectCredential` in `Direct/Credential.swift`, for cl_audit; nothing outside `Direct/` may
  name it, the direct read or its C calls.
- agent-usage's library is never in this repository, only copies of its headers (`CAgentUsageV2/`, `CAgentUsageDirect/`), taken whole
  from a release. AgentUsageExchange must link with the minimal variant: `tools/agent-usage.sh split`, and `link` and `test` with
  `AGENT_USAGE_LOCAL` set, after a change in `Exchange/` or `Direct/`. Both trap on nothing the library answers.
- Checks, under `~/.claude/bin/heavy.sh`: `Checks/run.sh <suite>` for what you touched and `swift test`. New rules get a
  property test in `Tests/`. Suites use sample addresses (example.com), throwaway homes and stand-ins; never the real Keychain,
  Terminal preferences or Claude Code folders. After a change in `tools/`: `tools/static-gates.py --update-sums`.
- Changes are pull requests with CI green and a review by another lane; merge with `--rebase`. A release is a PR that
  sets `VERSION` and adds a CHANGELOG entry, then main is tagged `v<VERSION>`. Tags are never moved or reused.
- Apps vendor a tag (`scripts/vendor.sh <tag>` in the app) and never edit their copy.
- Plain names: this is not a UI library.
