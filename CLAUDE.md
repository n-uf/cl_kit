cl_kit: the Swift modules shared by cl_audit and cl_quick (ProfileCore `Core/`, Runs `Run/`, ClaudeAuth `Auth/`,
AddressPrivacy `Privacy/` apart from the layers, and MenuRows `MenuRows/` on top of AddressPrivacy). See README.md.
- The kit holds only what both apps use; code only one app needs lives in that app (small, necessary exceptions only).

- Source only, built with `swiftc` (scripts/modules.sh); no SwiftPM, no Xcode project, no prebuilt binaries.
- Layers: ProfileCore never imports Runs or ClaudeAuth; Runs imports nothing of ours. Foundation only, no app's paths,
  words or global state, no logging. AddressPrivacy may use Apple's UI frameworks but imports nothing of ours, names no
  app, never logs, and no layer imports it. MenuRows imports AddressPrivacy only (and AppKit), holds no
  rule of its own, names no app, never logs, and nothing of ours imports it. The suites' lints hold this; keep them
  passing, never weaken them.
- The kit never reads the Keychain: an app that does passes its own `StoredSignInReader` (cl_audit's Keychain reader is
  its own). `Auth/Folder.swift` only names the item.
- Checks: `Checks/run.sh <suite>` for what you touched, under `~/.claude/bin/heavy.sh`. Suites use sample addresses
  (example.com), throwaway homes and stand-ins; never the real Keychain, Terminal preferences or Claude Code folders.
- Changes are pull requests with CI green and a review by another lane; merge with `--rebase`. A release is a PR that
  sets `VERSION` and adds a CHANGELOG entry, then main is tagged `v<VERSION>`. Tags are never moved or reused.
- Apps vendor a tag (`scripts/vendor.sh <tag>` in the app) and never edit their copy.
- Plain names: this is not a UI library.
