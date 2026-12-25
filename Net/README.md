# SafeNet

How an app asks the network, in one Swift module: a request in a session of its own that keeps nothing, a cap on the reply, and no
redirect to where it shouldn't go. Foundation, os and the C library only, no module of ours, no app's names, no sign-in's key in any
type. macOS only.

| File | What it holds |
| --- | --- |
| `AuthenticatedClient.swift` | `AuthenticatedClient.send(request)`: a request that carries a sign-in. Redirects only to the same host and port. Async, or with a `done` closure |
| `PublicClient.swift` | `PublicClient.send(request, redirects:)`: something public, fetched anonymously. The caller says which redirects are followed |
| `CappedSession.swift` | the one implementation behind both, and `RedirectPolicy`: `.sameOrigin` (the default), `.allowedHosts`, `.httpsOnly`, `.none` |
| `SafeNet.swift` | functions of the module itself (no type is named `SafeNet`, so `SafeNet.PublicClient` works too). `SafeNet.hardenProcessCaches(bundleIDs:)`: the process's shared URL cache off, and the `Cache.db` earlier versions left removed |

```swift
SafeNet.hardenProcessCaches(bundleIDs: ["com.example.app"])       // first thing in main

let (body, response) = try await AuthenticatedClient.send(request)
let (page, _) = try await PublicClient.send(request, redirects: .allowedHosts(["example.com", "www.example.com"]))
```

## Rules

- **https only.** Another address is refused (`URLError.unsupportedURL`) before anything is sent; a redirect to one is never followed.
- **A redirect that isn't followed is the answer**: its 3xx status, for the caller to look at. Every redirect is held against the
  address first asked, not against the one before it.
- **The cap holds twice**: on the length the reply announces, before its body, and on the bytes as they come (unpacked, if they were
  compressed). Past it the request is cancelled, what had come is dropped, and `URLError.dataLengthExceedsMaximum` is thrown.
- **A session's configuration given by the caller keeps nothing either**: its cache, its cookies and its credential storage are taken
  out of a copy.
- **One answer.** Cancelling the task ends the request at once with `URLError.cancelled`; whatever comes later finds nobody waiting.
- The purge removes `Cache.db`, `-journal`, `-wal` and `-shm` in a bundle's own cache folder, never through a link. It returns the ones
  the system wouldn't let go; the module itself never logs.
- `tools/static-gates.py network` keeps the shared session, the default configuration and the shared cache out of every module; the one
  line that turns the shared cache off is the exception.
