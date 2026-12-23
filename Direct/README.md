# AgentUsageDirect

Reading usage with an app's own credential, over agent-usage's consumer library: the reader that decides when to read, the reads, and
the model's rules as calls. **cl_audit only.** It sits on AgentUsageExchange. New in 2.0.

| File | What it holds |
| --- | --- |
| `Credential.swift` | `DirectCredential`, the one type of the kit that holds a raw token; `CredentialSource`, where the app gets one; `StoredCredential`, the same source as ClaudeAuth takes it (without the token) |
| `Transport.swift` | `HTTPTransport`: the app's network. The kit makes no request |
| `DirectReader.swift` | the actor: one profile's reader, its credential, `readSignIn`, `fetchUsage`, `read`, proofs, `save()`, `close()` |
| `ReaderEvents.swift` | what is told to the reader, what it asks to have done, what it shows |
| `SnapshotFile.swift` | where a reader is saved between runs |
| `DirectRead.swift` | a read's request and result, and a reading as a record to publish |
| `UsageRules.swift`, `Subscription.swift` | the library's operations (`au_eval`): replies, a profile, the status page, a purchase |
| `Host.swift`, `ReaderHandle.swift` | the callbacks and the library's reader |

## Use

```swift
let reader = try await DirectReader.open(.init(folder: folder, linked: seat, timing: .init(poll: 300, endpointSource: "endpoint"),
                                               snapshot: .init(folder: status, name: id), userAgent: "…"),
                                         exchange: exchange, credentials: store, http: network)
if case .healed(let why) = reader.start { … }                  // what was saved couldn't be used: a new reader, the file put aside

for action in try await reader.tick().actions {
    switch action {
    case .readSignIn(let generation): next = try await reader.readSignIn(generation: generation)
    case .fetchUsage(let request): (result, next) = try await reader.fetchUsage(request)
    …                                                          // each step may ask for more
    }
}
```

- The token goes from the app's source into the actor and from there into a request. A credential has no text, no JSON and no equality;
  the reader's state, its actions and its saved file name a sign-in by 8 hex characters of its hash.
- A start always resumes (`au_reader_resume`): a read that was under way when the program went away is made again, not waited for.
- A saved file the library refuses becomes `<name>.corrupt.json` (the last one only) and the reader starts new, so an agent that is
  started again and again never fails on the same file twice.
- The library asks for the credential and the network from inside a call, and wants the answer before it goes on. That wait is on the
  reader's own queue, never on one of Swift's threads, and has an end of its own. `close()` cancels a request under way.
- `ReaderAction.lookUp` and `.lookUpPlan` have no call of their own in the library: `fetchUsage(_:profile: true)` brings both with the
  numbers.
