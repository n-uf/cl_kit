// Auth checks for ClaudeAuth (Auth/): compiled against ClaudeAuth and ProfileCore ONLY (no app sources, no AppKit or
// SwiftUI). No real Keychain and no real `claude`: the stored reader, the runner and Terminal are fakes that record what
// they were asked. The folder's item names (known SHA-256 vectors), its environment, the one answer (verified, guessed,
// differs, none) and the matching rule, the stored reader's door, the sign-in watch, the runs and their guards (nothing
// started, nothing made, on a folder that isn't there), the bounded record read, and a lint that Auth/ stays shareable
// and never reads the Keychain. Fake data only: example.com addresses, zero-pattern ids, made-up tokens.
//
// Runs with HOME at Checks/.work/auth/home (Checks/run.sh sets and guards it); it makes folders only there.

import Foundation
import ProfileCore
@testable import ClaudeAuth

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/auth/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
func uuid(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }
let fm = FileManager.default
func mkdir(_ p: String) { try? fm.createDirectory(atPath: p, withIntermediateDirectories: true) }
func write(_ p: String, _ s: String) { try? Data(s.utf8).write(to: URL(fileURLWithPath: p)) }
func record(_ p: String, email: String?, account: String?, org: String?, orgName: String? = nil, plan: String? = nil) {
    var o: [String: Any] = [:]
    if let email { o["emailAddress"] = email }
    if let account { o["accountUuid"] = account }
    if let org { o["organizationUuid"] = org }
    if let orgName { o["organizationName"] = orgName }
    if let plan { o["planDisplayName"] = plan }
    let j: [String: Any] = email == nil && account == nil ? ["projects": [:]] : ["oauthAccount": o, "projects": [:]]
    try? JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: p))
}
/// A stored sign-in reader that stops the run if asked (an app passes its own; the kit reads no store).
struct NeverAsked: StoredSignInReader {
    func read(_ folder: AuthFolder, user: String) -> Login { fatalError("the stored sign-in was asked") }
}
/// The tools every section starts from: a stored reader, a runner and a Terminal that stop the run if called, so nothing
/// real is touched unless a section passes its own fake.
var fakes = AuthTools(stored: NeverAsked(),
                      run: { _ in fatalError("a real claude run was asked") },
                      openTerminal: { _ in fatalError("Terminal was asked") },
                      mayLaunch: { _, f in f.isReady }, readRecord: { RecordFile.oauthAccount($0) },
                      environment: { [:] }, userName: "ann")
func bobWord() -> SignedInAccount { SignedInAccount(email: "bob@example.com", organizationName: "Example Org", origin: .process) }
/// Every directory under the home folder now (to see that nothing here made one).
func dirs() -> Set<String> {
    var out = Set<String>()
    let e = fm.enumerator(atPath: home)
    while let p = e?.nextObject() as? String {
        var d: ObjCBool = false
        if fm.fileExists(atPath: home + "/" + p, isDirectory: &d), d.boolValue { out.insert(p) }
    }
    return out
}

// ============ 1. the folder: default or not, the record, the Keychain item's names ============
do {
    mkdir(home + "/.claude")
    for spelling in ["~/.claude", home + "/.claude", home + "/.claude/", "~/.Claude", home + "/./.claude"] {
        check(AuthFolder(path: spelling, home: home).isDefault, "the default folder however it is spelled: \(spelling)")
    }
    try? fm.createSymbolicLink(atPath: home + "/claude-link", withDestinationPath: home + "/.claude")
    check(AuthFolder(path: "~/claude-link", home: home).isDefault, "a link to ~/.claude is the default folder")
    check(!AuthFolder(path: "~/.claude-work", home: home).isDefault && !AuthFolder(path: "~/.claude/work", home: home).isDefault,
          "another folder, or one inside ~/.claude, is not the default one")
    check(AuthFolder(path: "~/.claude-work", isDefault: true, home: home).isDefault, "the app's own answer wins when it gives one")
    check(AuthFolder(path: "~/.claude-work", home: home).path == home + "/.claude-work", "~ is expanded")

    let def = AuthFolder(path: "~/.claude", home: home)
    check(def.recordPath == home + "/.claude.json", "the default folder's record is ~/.claude.json")
    check(AuthFolder(path: "~/.claude-work", home: home).recordPath == home + "/.claude-work/.claude.json", "any other's is inside it")

    check(def.keychainItems == ["Claude Code-credentials"] && def.keychainItem == "Claude Code-credentials",
          "the default folder's item: \(def.keychainItems)")
    let work = AuthFolder(path: "/tmp/sample/.claude-work", home: home)
    // known vectors (shasum -a 256 of the path as CLAUDE_CONFIG_DIR is set, and with a trailing slash)
    check(work.keychainItems == ["Claude Code-credentials-5a84af42", "Claude Code-credentials-0cab8c8c"],
          "another folder's items: the name, \"-\" and 8 hex of the path's SHA-256: \(work.keychainItems)")
    check(work.keychainItem == "Claude Code-credentials-5a84af42", "the folder's own item comes first")
    check(AuthFolder.sha8("/tmp/sample/.claude-work") == "5a84af42", "sha8")
}

// ============ 2. the environment a claude run gets ============
do {
    var base = ["HOME": home, "PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": "/tmp/elsewhere", "KEEP": "1"]
    for k in AuthFolder.providerVariables { base[k] = "set-by-the-shell" }
    let other = AuthFolder(path: "~/.claude-work", home: home).environment(base)
    check(AuthFolder.providerVariables.allSatisfy { other[$0] == nil }, "no key, token or other provider is passed on")
    check(other["CLAUDE_CONFIG_DIR"] == home + "/.claude-work", "another folder: CLAUDE_CONFIG_DIR is that folder, never the shell's")
    check(other["KEEP"] == nil && other["HOME"] == home, "an allow-list: HOME stays, anything not on it (KEEP) doesn't")
    check(other["PATH"] == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/bin", "the install places first on PATH: \(other["PATH"] ?? "")")
    check(AuthFolder(path: "~/.claude-work", home: home).environment(base, claude: "/opt/sample/bin/claude")["PATH"]
            == "/opt/sample/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/bin"
          && other["DISABLE_TELEMETRY"] == "1" && other["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == nil
          && AuthFolder(path: "~/.claude-work", home: home).environment(base, traceless: true)["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == "1",
          "claude's own folder first when given; non-essential traffic off; traceless only when asked")
    let def = AuthFolder(path: "~/.claude", home: home).environment(base)
    check(def["CLAUDE_CONFIG_DIR"] == nil, "the default folder: CLAUDE_CONFIG_DIR unset (set, Claude Code takes it for a custom folder)")
    check(AuthFolder(path: "~/.claude", home: home).environment([:])["PATH"] == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
          "no PATH: no empty entry (the current folder) at its end")
    check(AuthFolder(path: "~/.claude", home: home).environment(["PATH": ""])["PATH"] == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
          && AuthFolder(path: "~/.claude", home: home).environment(["PATH": ":/usr/bin::"])["PATH"] == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/bin",
          "an empty PATH or empty entries in it: none kept")
    check(AuthFolder.providerVariables.contains("ANTHROPIC_BASE_URL") && AuthFolder.providerVariables.contains("ANTHROPIC_CUSTOM_HEADERS"),
          "a base URL or extra headers from the shell never reach a run (the sign-in would go to another host)")
}

// ============ 3. ready to run claude on: never made, never a link ============
do {
    mkdir(home + "/real-folder")
    write(home + "/a-file", "x")
    try? fm.createSymbolicLink(atPath: home + "/folder-link", withDestinationPath: home + "/real-folder")
    check(AuthFolder(path: "~/real-folder", home: home).isReady, "a plain folder is ready")
    check(!AuthFolder(path: "~/no-such-folder", home: home).isReady, "a folder that isn't there isn't")
    check(!fm.fileExists(atPath: home + "/no-such-folder"), "...and asking didn't make it")
    check(!AuthFolder(path: "~/folder-link", home: home).isReady, "a link isn't ready (launching never goes through one)")
    check(!AuthFolder(path: "~/folder-link/", home: home).isReady && !AuthFolder(path: home + "/folder-link//", home: home).isReady,
          "a link named with a trailing slash isn't either (lstat would follow it)")
    check(AuthFolder(path: "~/real-folder/", home: home).isReady, "a plain folder with a trailing slash is")
    check(!AuthFolder(path: "~/a-file", home: home).isReady, "a file isn't")
    check(AuthFolder(path: "~/.claude", home: home).isReady, "the default folder always is")
}

// ============ 4. identity: each source, the matching rule, the one answer ============
do {
    let r = SignedInAccount.record(["accountUuid": uuid(1), "emailAddress": "ann@example.com", "organizationUuid": uuid(51),
                                    "organizationName": "Example Org", "planDisplayName": "Ultra", "accessToken": "never-read"])
    check(r?.accountID == uuid(1) && r?.email == "ann@example.com" && r?.organizationID == uuid(51) && r?.organizationName == "Example Org"
          && r?.plan == "Ultra" && r?.origin == .record && r?.source == .guessed, "the record: its named fields, guessed")
    check(SignedInAccount.record(nil) == nil && SignedInAccount.record(["planDisplayName": "Max"]) == nil
          && SignedInAccount.record(["emailAddress": "  "]) == nil, "a record that names nobody: signed out")

    let p = SignedInAccount.process(["email": "ANN@example.com", "organization": "Example Org", "subscriptionType": "max", "apiProvider": "firstParty"])
    check(p?.email == "ANN@example.com" && p?.organizationName == "Example Org" && p?.accountID == nil && p?.source == .verified,
          "a running claude's initialize account: address and organisation name, verified")
    check(SignedInAccount.process(["apiProvider": "firstParty"]) == nil && SignedInAccount.process(nil) == nil,
          "a process that names nobody (a key, a token)")

    let reply = try! JSONSerialization.data(withJSONObject: ["account": ["uuid": uuid(1), "email_address": "ann@example.com"],
                                                             "organization": ["uuid": uuid(51), "name": "Example Org"]])
    let s = SignedInAccount.server(reply)
    check(s?.accountID == uuid(1) && s?.email == "ann@example.com" && s?.organizationID == uuid(51) && s?.source == .verified,
          "Anthropic's reply about the sign-in: ids, address, organisation, verified")
    check(SignedInAccount.server(Data("not json".utf8)) == nil && SignedInAccount.server(Data("{}".utf8)) == nil, "a reply naming nobody")

    // matching
    check(p!.maybeSame(r!) && r!.maybeSame(p!), "no id on one side: the address (any case) and the organisation's name")
    check(!SignedInAccount(email: "ann@example.com", organizationName: "Other Org", origin: .process).maybeSame(r!),
          "the same address in another organisation: another account (a personal plan and a team seat)")
    check(SignedInAccount(email: "ann@example.com", origin: .process).maybeSame(r!), "an organisation only one side names doesn't tell them apart")
    check(!SignedInAccount(email: "bob@example.com", organizationName: "Example Org", origin: .process).maybeSame(r!), "another address")
    check(!SignedInAccount(organizationName: "Example Org", origin: .process).maybeSame(SignedInAccount(organizationName: "Example Org", origin: .record)),
          "no address and no id: never the same")
    check(SignedInAccount(accountID: uuid(1).uppercased(), organizationID: uuid(51), origin: .server).maybeSame(r!),
          "both with ids: the ids, whatever the case")
    check(!SignedInAccount(accountID: uuid(2), email: "ann@example.com", organizationID: uuid(51), origin: .server).maybeSame(r!),
          "both with ids: the ids decide, not the address")
    check(!SignedInAccount(accountID: uuid(1), organizationID: uuid(52), origin: .server).maybeSame(r!), "the same id in another organisation")
    check(SignedInAccount(accountID: uuid(3), organizationID: "", origin: .server).organizationID == nil
          && SignedInAccount(accountID: uuid(3), organizationID: " ", origin: .server).maybeSame(SignedInAccount(accountID: uuid(3), origin: .record)),
          "an empty organisation is kept as none, and none on both sides is the same")
    check(SignedInAccount(accountID: uuid(3), origin: .server).match(SignedInAccount(accountID: uuid(3), organizationID: uuid(51), origin: .record)) == .seatNotKnown,
          "both with ids: an organisation only one side has is the same account, its seat not known (the one comparison)")
    check(SignedInAccount(email: " ann@example.com\n", origin: .process).email == "ann@example.com"
          && SignedInAccount(email: "ann@example.com ", origin: .process).maybeSame(r!), "values are kept trimmed")
    check(p!.match(r!) == .seat && SignedInAccount(email: "ann@example.com", origin: .process).match(r!) == .seatNotKnown
          && bobWord().match(r!) == .different, "match: seat, seat not known, different")
    check(!SignedInAccount(email: "ann@example.com", organizationID: uuid(52), organizationName: "Example Org", origin: .server).maybeSame(r!),
          "by address: the organisations' ids when both have one, before their names")
    check(r!.identity == AccountIdentity(account: uuid(1), email: "ann@example.com", organization: uuid(51), organizationName: "Example Org",
                                         source: .guessed),
          "ProfileCore's identity from it")

    // the one answer
    let none = FolderSignIn.answer(record: nil, verified: nil)
    check(none.verdict == .none && none.account == nil, "nobody named: none")
    let guessed = FolderSignIn.answer(record: r, verified: nil)
    check(guessed.verdict == .guessed && guessed.account == r && guessed.account?.source == .guessed, "the record alone: guessed")
    let agreed = FolderSignIn.answer(record: r, verified: p)
    check(agreed.verdict == .verified && agreed.account?.accountID == uuid(1) && agreed.account?.organizationID == uuid(51)
          && agreed.account?.email == "ANN@example.com" && agreed.account?.plan == "Ultra" && agreed.account?.source == .verified,
          "the process agrees with the record: verified, with the record's ids and plan")
    let bob = SignedInAccount(email: "bob@example.com", organizationName: "Example Org", origin: .process)
    let differs = FolderSignIn.answer(record: r, verified: bob)
    check(differs.verdict == .differs && differs.account == bob && differs.record == r,
          "the process names another account than the record: differs, the process's word is the account")
    let loose = FolderSignIn.answer(record: r, verified: SignedInAccount(email: "ann@example.com", origin: .process))
    check(loose.verdict == .seatNotKnown && loose.account?.accountID == nil && loose.account?.organizationID == nil && loose.account?.plan == nil
          && loose.record == r, "the same address but no organisation to compare: seat not known, without the record's ids or plan (maybe another seat's)")
    let alone = FolderSignIn.answer(record: nil, verified: s)
    check(alone.verdict == .verified && alone.account == s, "a verified word with no record: verified")
    check(FolderSignIn.answer(record: nil, verified: r).verdict == .none, "a record passed as the verified word is never taken for one")
    check(agreed.isSignedIn(to: SignedInAccount(accountID: uuid(1), organizationID: uuid(51), origin: .record))
          && !none.isSignedIn(to: r!), "isSignedIn(to:)")
}

// ============ 4b. the account rule, settled: one case per disagreement (D1-D5) and per risk ============
// Samples: wu@example.com with a personal plan and a Team seat (one address, one account id, two organisations), and
// zedekiah@example.com. Ids are zero-pattern; nothing real is read.
do {
    let wuID = uuid(101), zedID = uuid(102), personal = uuid(151), team = uuid(152)
    let wuPersonal = SignedInAccount(accountID: wuID, email: "wu@example.com", organizationID: personal,
                                     organizationName: "Wu Personal", plan: "Max", origin: .record)
    let wuTeam = SignedInAccount(accountID: wuID, email: "wu@example.com", organizationID: team,
                                 organizationName: "Example Team", plan: "Team", origin: .record)
    let zed = SignedInAccount(accountID: zedID, email: "zedekiah@example.com", organizationID: uuid(153),
                              organizationName: "Zed Org", plan: "Pro", origin: .record)
    /// A running claude's `initialize` account, as it says it (an address and maybe its organisation's name; no ids).
    func word(_ email: String, _ org: String?) -> SignedInAccount {
        var a: [String: Any] = ["email": email]
        if let org { a["organization"] = org }
        return SignedInAccount.process(a)!
    }

    // D1 · signed in when the id OR the address names someone
    let idOnly = SignedInAccount.record(["accountUuid": wuID, "organizationUuid": personal])
    let addressOnly = SignedInAccount.record(["emailAddress": "wu@example.com"])
    check(FolderSignIn.answer(record: idOnly, verified: nil).isSignedIn && FolderSignIn.answer(record: addressOnly, verified: nil).isSignedIn,
          "D1: a record with an account id alone, or an address alone, is signed in")
    check(FolderSignIn.answer(record: nil, verified: word("wu@example.com", nil)).isSignedIn,
          "D1: a running claude's word alone (an address, no id) is signed in")
    check(!FolderSignIn.answer(record: SignedInAccount.record(["planDisplayName": "Max"]), verified: nil).isSignedIn,
          "D1: a record that names nobody is signed out")

    // D2 · a personal plan and a Team seat on one address are two seats
    check(wuPersonal.match(wuTeam) == .different && !wuPersonal.identity.matches(wuTeam.identity),
          "D2: one address, one account id, two organisations: two seats (both comparisons are one)")
    let teamWord = FolderSignIn.answer(record: wuPersonal, verified: word("wu@example.com", "Example Team"))
    check(teamWord.verdict == .differs && teamWord.account?.organizationID == nil && teamWord.account?.plan == nil
          && teamWord.numbersBelongTo?.organizationName == "Example Team" && teamWord.numbersBelongTo?.organizationID != personal,
          "D2: the process on the Team seat, the record on the personal plan: differs, the numbers the Team seat's, nothing of the personal plan's")
    let noOrg = FolderSignIn.answer(record: wuTeam, verified: word("wu@example.com", nil))
    check(noOrg.verdict == .seatNotKnown && noOrg.account?.accountID == nil && noOrg.account?.organizationID == nil
          && noOrg.account?.plan == nil && noOrg.numbersBelongTo == noOrg.verified,
          "D2: only one side names an organisation: same address, seat not known, no plan or ids borrowed from the record")

    // D3 · a verified word beats the record, and the numbers stay with it
    let landed = FolderSignIn.answer(record: zed, verified: word("wu@example.com", "Wu Personal"))
    check(landed.verdict == .differs && landed.account?.email == "wu@example.com" && landed.record == zed
          && landed.numbersBelongTo?.email == "wu@example.com" && landed.numbersBelongTo?.accountID != zedID,
          "D3: the process says wu, the record zedekiah: differs, the numbers wu's, never moved to zedekiah")
    let serverReply = try! JSONSerialization.data(withJSONObject: ["account": ["uuid": wuID, "email_address": "wu@example.com"],
                                                                   "organization": ["uuid": personal, "name": "Wu Personal"]])
    let server = SignedInAccount.server(serverReply)
    check(FolderSignIn.answer(record: wuTeam, verified: server).verdict == .differs
          && FolderSignIn.answer(record: wuTeam, verified: server).numbersBelongTo?.organizationID == personal,
          "D3: Anthropic's reply for the stored sign-in is the same kind of verified word: it beats the record")
    let agreed = FolderSignIn.answer(record: wuPersonal, verified: server)
    check(agreed.verdict == .verified && agreed.numbersBelongTo?.plan == "Max" && agreed.numbersBelongTo?.organizationID == personal,
          "D3: the verified word and the record on one seat: verified, the record's plan added")
    check(FolderSignIn.answer(record: wuPersonal, verified: nil).numbersBelongTo == nil,
          "D3: the record alone is a guess: no numbers are its")

    // D4 · the kit answers Claude Code's account only, and calls nothing plainly "in use" (the lint in 9 holds the names)
    check(FolderSignIn.answer(record: wuPersonal, verified: nil).account == wuPersonal, "D4: Claude Code's account is the folder's")

    // D5 · the organisation's id decides when both have one; else its name, case not counting
    check(FolderSignIn.answer(record: wuTeam, verified: word("WU@example.com", "EXAMPLE TEAM")).verdict == .verified,
          "D5: the name in another case is the same organisation")
    let renamedByID = SignedInAccount(accountID: wuID, organizationID: team, organizationName: "Another Name", origin: .server)
    check(renamedByID.match(wuTeam) == .seat, "D5: the ids agree: the names don't count")
    check(SignedInAccount(accountID: wuID, organizationID: personal, organizationName: "Example Team", origin: .server).match(wuTeam) == .different,
          "D5: the ids differ: the same name doesn't make them one")

    // a verified word filled from the record on its seat (what an app's own trail uses)
    let filled = word("wu@example.com", "Wu Personal").filled(from: wuPersonal)
    check(filled.accountID == wuID && filled.organizationID == personal && filled.plan == "Max" && filled.origin == .process,
          "filled(from:): the word keeps its own origin and takes the record's ids, organisation id and plan")
    let teamWordAlone = word("wu@example.com", "Example Team"), noOrgWord = word("wu@example.com", nil)
    check(teamWordAlone.filled(from: wuPersonal) == teamWordAlone && noOrgWord.filled(from: wuTeam) == noOrgWord
          && word("zedekiah@example.com", nil).filled(from: wuPersonal) == word("zedekiah@example.com", nil),
          "filled(from:): another seat, a seat not known or another account: nothing taken")
}

// ============ 4c. the one folder reader ============
do {
    mkdir(home + "/.claude-reader")
    let folder = AuthFolder(path: "~/.claude-reader", home: home)
    var parses = 0
    // the record's real file and parse, with a stamp that moves by each write here (no waiting on the clock)
    var writes = 0
    func write(_ email: String?, _ account: String?, _ org: String?, orgName: String? = nil, plan: String? = nil) {
        record(folder.recordPath, email: email, account: account, org: org, orgName: orgName, plan: plan); writes += 1
    }
    let stamp: (String) -> RecordStamp = { fm.fileExists(atPath: $0) ? RecordStamp(size: UInt64(writes)) : .none }
    let reader = FolderRecordReader(parse: { parses += 1; return RecordFile.oauthAccount($0) }, stamp: stamp)
    check(reader.look(folder) == FolderRecordReader.Look(account: nil, stamp: .none, generation: 0, changed: false) && parses == 0,
          "no record: nobody, nothing parsed")
    write("wu@example.com", uuid(101), uuid(151), orgName: "Wu Personal", plan: "Max")
    var l = reader.look(folder)
    check(l.account?.accountID == uuid(101) && l.account?.organizationName == "Wu Personal" && !l.changed && l.generation == 0 && parses == 1,
          "the first parse: the record's named fields, no change")
    check(!reader.look(folder).changed && parses == 1, "an unchanged stamp: not parsed again")
    write("wu@example.com", uuid(101), uuid(151), orgName: "Wu Personal", plan: "Max 20x")
    l = reader.look(folder)
    check(!l.changed && l.generation == 0 && l.account?.plan == "Max 20x" && parses == 2, "rewritten for the same seat: parsed, no change")
    write("wu@example.com", uuid(101), nil)
    check(reader.look(folder).generation == 0, "the organisation lost (a seat only not known now): the same account, no change")
    write("wu@example.com", uuid(101), uuid(151), orgName: "Wu Personal")
    check(reader.look(folder).generation == 0, "...and gained back: no change")
    write("wu@example.com", uuid(101), uuid(152), orgName: "Example Team")
    // two callers (the menu, the watch) each keep the generation they last saw: each sees the change, whoever parsed it
    let menuSaw = 0, watchSaw = 0
    let first = reader.look(folder), second = reader.look(folder)
    check(first.changed && !second.changed && first.generation == 1 && second.generation == 1
          && second.generation != menuSaw && second.generation != watchSaw,
          "another seat now (the organisation's id differs): one change, seen by every caller through the generation")
    write(nil, nil, nil)
    l = reader.look(folder)
    check(l.changed && l.generation == 2 && l.account == nil, "signed out: a change, nobody named")
    write("wu@example.com", uuid(101), uuid(152))
    check(reader.look(folder).generation == 3, "signed in after it: a change")
    reader.forget(path: folder.recordPath)
    write("zedekiah@example.com", uuid(102), uuid(153))
    check(!reader.look(folder).changed && reader.look(folder).generation == 0, "forgotten: the next look is a first parse")
    // the watch and the authenticator read through the one reader: one parse for both
    var w = SignInChangeWatch()
    var tools = fakes; tools.reader = reader; tools.readRecord = { _ in fatalError("the reader was passed: readRecord isn't asked") }
    let auth = Authenticator(folder, tools: tools)
    let before = parses
    check(!w.look(reader, folder: folder) && auth.record()?.accountID == uuid(102) && parses == before,
          "the watch and Authenticator.record share the reader's parse")
    write("wu@example.com", uuid(101), uuid(152))
    check(w.look(reader, folder: folder) && parses == before + 1 && auth.record()?.accountID == uuid(101) && parses == before + 1,
          "another account: the watch says so, both read the one new parse")
    write(nil, nil, nil)
    check(!w.look(reader, folder: folder) && reader.look(folder).generation > 0,
          "signed out: no change for the watch (it says only that another account signed in), a change for the reader")
    // a parse a write overtook is never kept
    var tick = 0
    let racing = FolderRecordReader(parse: { _ in parses += 1; return ["emailAddress": "wu@example.com"] },
                                    stamp: { _ in tick += 1; return RecordStamp(size: UInt64(tick)) })
    parses = 0
    _ = racing.look(path: "/nowhere"); _ = racing.look(path: "/nowhere")
    check(parses == 2, "the stamp moved while it read: not kept, parsed again next look")
    check(mkfifo(home + "/.claude-reader/fifo.json", 0o600) == 0, "a FIFO made")
    let t = Date()
    check(FolderRecordReader().look(path: home + "/.claude-reader/fifo.json").account == nil && Date().timeIntervalSince(t) < 2,
          "a FIFO: nobody, at once")
}

// ============ 5. the stored sign-in: through the app's own reader ============
do {
    let folder = AuthFolder(path: "/tmp/sample/.claude-work", home: home)
    final class Reader: StoredSignInReader {
        var asked: [(String, String)] = []
        func read(_ folder: AuthFolder, user: String) -> Login {
            asked.append((folder.path, user))
            // (what an app's reader does with the key it read: its hash goes on, the key doesn't)
            return SignInMetadata(keyHash8: AuthFolder.sha8("sk-made-up-0000"), expiresAt: Date(timeIntervalSince1970: 1_800_000_000), plan: "max")
                .map(Login.signedIn) ?? .unreadable
        }
    }
    let reader = Reader()
    var tools = fakes
    tools.stored = reader; tools.userName = "ann"
    if case let .signedIn(m)? = Authenticator(folder, tools: tools).readSignIn() {
        check(m.keyHash8 == AuthFolder.sha8("sk-made-up-0000") && m.expiresAt == Date(timeIntervalSince1970: 1_800_000_000) && m.plan == "max",
              "the reader's answer as it gave it")
        check(!"\(m)".contains("made-up") && !m.expired(at: Date(timeIntervalSince1970: 1_799_999_999)) && m.expired(at: Date(timeIntervalSince1970: 1_800_000_000)),
              "nothing of the key is in it; it has run out from its end on")
    } else { check(false, "Authenticator.readSignIn asks the app's reader") }
    check(["sk-made-up-0000", "", "1234567", "123456789", "1234567g", "ABCDEF12"].allSatisfy { SignInMetadata(keyHash8: $0, expiresAt: nil, plan: nil) == nil },
          "8 lowercase hex characters or nothing: a key can't be passed as its hash")
    check(reader.asked.count == 1 && reader.asked[0].0 == folder.path && reader.asked[0].1 == "ann",
          "the reader is asked once, for the folder and the tools' user name")
    // an app that never reads the store passes no reader: nothing is read, nothing is asked
    tools.stored = nil
    check(Authenticator(folder, tools: tools).readSignIn() == nil && AuthTools.system.stored == nil,
          "no reader: readSignIn is nil, and the plain system tools carry none")
}

// ============ 6. the sign-in watch ============
do {
    mkdir(home + "/.claude-watch")
    let folder = AuthFolder(path: "~/.claude-watch", home: home)
    var tools = fakes
    tools.mayLaunch = { _, _ in false }
    let auth = Authenticator(folder, tools: tools)
    var w = SignInChangeWatch()
    var reads = 0
    func look() -> Bool { w.look(stamp: auth.recordStamp()) { reads += 1; return auth.record() } }

    check(!look() && w.seen == nil && reads == 0, "no record: nothing read, no change")
    record(folder.recordPath, email: "ann@example.com", account: uuid(1), org: uuid(51))
    check(!look() && w.seen?.accountID == uuid(1) && reads == 1, "the first account named isn't a change")
    check(!look() && reads == 1, "an unchanged record isn't read again")
    record(folder.recordPath, email: "ann@example.com", account: uuid(1), org: uuid(51), plan: "Max")
    check(!look() && reads == 2, "rewritten for the same account: read, no change")
    record(folder.recordPath, email: nil, account: nil, org: nil)
    check(!look() && w.seen?.accountID == uuid(1), "signed out: no change, the last account kept")
    record(folder.recordPath, email: "bob@example.com", account: uuid(2), org: uuid(51))
    check(look() && w.seen?.accountID == uuid(2), "signed in to another account: a change")
    record(folder.recordPath, email: "bob@example.com", account: uuid(2).uppercased(), org: uuid(51))
    check(!look(), "the same id in another case: no change")
    check(auth.signIn().verdict == .guessed && auth.signIn().account?.email == "bob@example.com", "the answer from the record: guessed")
    check(auth.signIn(verified: SignedInAccount.process(["email": "bob@example.com"])).verdict == .seatNotKnown,
          "...with a process's word that names no organisation (the record names one): seat not known")
    check(auth.signIn(verified: SignedInAccount(email: "bob@example.com", organizationID: uuid(51), origin: .server)).verdict == .verified,
          "...verified with a word on the same seat")
}

// ============ 7. the runs: renew, sign-out, sign-in, and their guards ============
do {
    mkdir(home + "/.claude-runs")
    let folder = AuthFolder(path: "~/.claude-runs", home: home)
    record(folder.recordPath, email: "ann@example.com", account: uuid(1), org: uuid(51))
    var ran: [ClaudeCommand] = [], launches: [String] = [], opened: [URL] = []
    var exit: Int32? = 0
    var tools = fakes
    tools.run = { ran.append($0); return exit }
    tools.openTerminal = { opened.append($0); return true }
    tools.environment = { ["PATH": "/usr/bin", "ANTHROPIC_API_KEY": "made-up", "CLAUDE_CONFIG_DIR": "/tmp/elsewhere"] }
    tools.mayLaunch = { what, f in launches.append(what); return f.isReady }
    let auth = Authenticator(folder, tools: tools)
    let claude = "/opt/sample/bin/claude"
    try? fm.createSymbolicLink(atPath: home + "/.claude-runs-link", withDestinationPath: home + "/.claude-runs")
    let before = dirs()

    // renew
    check(auth.renew(claude: claude) == .done && ran.count == 1, "renew runs once")
    check(ran.last == ClaudeCommand(executable: claude, arguments: ["-p", "Reply with OK.", "--model", "haiku", "--no-session-persistence"],
                                    environment: folder.environment(tools.environment(), claude: claude), timeout: 120),
          "renew: the one-line prompt on Haiku, nothing saved, on this folder only, 2 minutes at most")
    check(ran.last?.environment["CLAUDE_CONFIG_DIR"] == folder.path && ran.last?.environment["ANTHROPIC_API_KEY"] == nil, "renew's environment")
    let ann = SignedInAccount(accountID: uuid(1), organizationID: uuid(51), origin: .record)
    check(auth.renew(claude: claude, expecting: ann) == .done && ran.count == 2, "renew for the account the folder is signed in to")
    check(auth.renew(claude: claude, expecting: SignedInAccount(accountID: uuid(2), organizationID: uuid(51), origin: .record)) == .otherAccount
          && ran.count == 2, "the folder signed in to another account: never renewed in this one's name, nothing runs")
    var noRecord = tools; noRecord.readRecord = { _ in nil }
    check(Authenticator(folder, tools: noRecord).renew(claude: claude, expecting: ann) == .otherAccount && ran.count == 2,
          "a record naming nobody (signed out, unreadable, too large): not renewed for the account expected")
    check(Authenticator(folder, tools: noRecord).renew(claude: claude) == .done && ran.count == 3, "...while renew with no account expected runs")
    check(auth.renew(claude: claude, expecting: SignedInAccount(email: "ann@example.com", origin: .record)) == .otherAccount && ran.count == 3,
          "an account expected by its address alone: not renewed (the seat on that address may be another)")
    exit = 1
    check(auth.renew(claude: claude) == .failed, "a run that ends badly: failed")
    exit = nil
    check(auth.renew(claude: claude) == .failed, "a run that couldn't start or timed out: failed")
    exit = 0

    // sign-out
    let n = ran.count
    check(auth.signOut(claude: claude) == .done && ran.count == n + 1 && ran.last?.arguments == ["auth", "logout"]
          && ran.last?.environment["CLAUDE_CONFIG_DIR"] == folder.path, "sign-out: claude auth logout on this folder")
    check(launches.contains("renew") && launches.contains("logout"), "every run asks the guard first: \(launches)")

    // sign-in
    let script = URL(fileURLWithPath: home + "/sign-in.command"), marker = URL(fileURLWithPath: home + "/signed-in.done")
    check(auth.startSignIn(claude: claude, email: "o'neil@example.com", script: script, marker: marker) == .done && opened == [script],
          "the sign-in script is written and opened in Terminal")
    let withBackslash = SignInScript.lines(claude: claude, folder: folder, email: nil, shown: #"~/a\cb"#)
    check(withBackslash.contains(#"print -r -- 'Signing in to Claude Code for ~/a\cb…'"#) && !withBackslash.contains { $0.hasPrefix("echo '") },
          "the lines it shows are printed raw (zsh's echo would take a backslash for an escape)")
    let text = (try? String(contentsOf: script, encoding: .utf8)) ?? ""
    let mode = ((try? fm.attributesOfItem(atPath: script.path))?[.posixPermissions] as? NSNumber)?.intValue
    check(mode == 0o700, "the script is the owner's only")
    write(script.path, "an older script")
    _ = try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: script.path)
    check(auth.startSignIn(claude: claude, email: nil, script: script) == .done
          && ((try? fm.attributesOfItem(atPath: script.path))?[.posixPermissions] as? NSNumber)?.intValue == 0o700
          && !((try? String(contentsOf: script, encoding: .utf8)) ?? "").contains("older"), "a script left from before is replaced, owner only")
    _ = auth.startSignIn(claude: claude, email: "o'neil@example.com", script: script, marker: marker)
    check(text.contains("export CLAUDE_CONFIG_DIR='\(folder.path)'") && text.contains("unset " + AuthFolder.providerVariables.joined(separator: " ")),
          "the script: this folder, no key or other provider")
    check(text.contains("'\(claude)' auth login --claudeai --email 'o'\\''neil@example.com'"), "claude auth login --email, the address quoted")
    check(text.contains("if [ $s -eq 0 ]; then : > '\(marker.path)'; fi"), "the marker when the login ended well")
    check(!text.contains("rm -f"), "the script stays unless asked to remove itself")
    check(launches.last == "login", "the sign-in asks the guard too")
    let def = SignInScript.lines(claude: claude, folder: AuthFolder(path: "~/.claude", home: home), email: nil, removesItself: true, shown: "~/.claude")
    check(def.contains("unset CLAUDE_CONFIG_DIR") && !def.contains { $0.hasPrefix("export CLAUDE_CONFIG_DIR") }
          && def.contains("'\(claude)' auth login --claudeai") && def[1] == "rm -f -- \"$0\"" && def.contains("print -r -- 'Signing in to Claude Code for ~/.claude…'"),
          "the default folder signs in with CLAUDE_CONFIG_DIR unset; a script asked to removes itself first")

    // a folder that isn't there: nothing starts and nothing is made
    let gone = Authenticator(AuthFolder(path: "~/.claude-gone", home: home), tools: tools)
    let ranBefore = ran.count, openedBefore = opened.count
    let goneScript = URL(fileURLWithPath: home + "/gone.command")
    check(gone.renew(claude: claude) == .folderNotReady && gone.signOut(claude: claude) == .folderNotReady
          && gone.startSignIn(claude: claude, email: "ann@example.com", script: goneScript) == .folderNotReady,
          "a folder that isn't there: folderNotReady for each")
    check(ran.count == ranBefore && opened.count == openedBefore && !fm.fileExists(atPath: goneScript.path), "...nothing ran, opened or written")
    check(!fm.fileExists(atPath: home + "/.claude-gone"), "...and the folder wasn't made")
    // a link to a folder: never launched through
    check(Authenticator(AuthFolder(path: "~/.claude-runs-link", home: home), tools: tools).renew(claude: claude) == .folderNotReady,
          "a link to a folder: not launched through")
    // the app's own guard decides
    var no = tools; no.mayLaunch = { _, _ in false }
    check(Authenticator(folder, tools: no).renew(claude: claude) == .folderNotReady && ran.count == ranBefore, "the app's guard says no: nothing runs")
    check(dirs() == before, "one profile, one folder: no folder was made by any of it (\(dirs().subtracting(before)))")
}

// ============ 8. the record, read safely ============
do {
    mkdir(home + "/rec")
    record(home + "/rec/ok.json", email: "ann@example.com", account: uuid(1), org: uuid(51))
    check(RecordFile.oauthAccount(home + "/rec/ok.json")?["accountUuid"] as? String == uuid(1), "a plain record is read")
    check(mkfifo(home + "/rec/fifo.json", 0o600) == 0, "a FIFO made")
    let t = Date()
    check(RecordFile.oauthAccount(home + "/rec/fifo.json") == nil && Date().timeIntervalSince(t) < 2, "a FIFO returns nil at once")
    write(home + "/rec/big.json", String(repeating: " ", count: 2048) + "{}")
    check(RecordFile.oauthAccount(home + "/rec/big.json", max: 1024) == nil, "a record over the cap isn't read")
    check(RecordFile.oauthAccount(home + "/rec/none.json") == nil && RecordFile.oauthAccount(home + "/rec") == nil, "none, or a folder")
    check(RecordFile.read(home + "/rec/ok.json", max: .max) != nil && RecordFile.read(home + "/rec/ok.json", max: -1) == nil
          && RecordFile.read(home + "/rec/ok.json", max: 1 << 20)?.isEmpty == false,
          "RecordFile.read: Int.max as the cap doesn't trap, a negative one reads nothing")
}

// ============ 8b. the real runners' timeouts, with harmless stand-ins (sleep, true, false) ============
do {
    var t = Date()
    check(AuthRun.system(ClaudeCommand(executable: "/bin/sleep", arguments: ["5"], environment: [:], timeout: 1)) == nil
          && Date().timeIntervalSince(t) < 4, "a claude run that runs out of time: stopped, nil")
    check(AuthRun.system(ClaudeCommand(executable: "/usr/bin/true", arguments: [], environment: [:], timeout: 5)) == 0
          && AuthRun.system(ClaudeCommand(executable: "/usr/bin/false", arguments: [], environment: [:], timeout: 5)) == 1
          && AuthRun.system(ClaudeCommand(executable: home + "/no-such-program", arguments: [], environment: [:], timeout: 5)) == nil,
          "a run's status; nil when it can't start")
    // what the run started goes with it: a child of a run that runs out of time is gone too (its own process group)
    let childFile = home + "/auth-child.pid"
    try? FileManager.default.removeItem(atPath: childFile)
    t = Date()
    let timedOut = AuthRun.system(ClaudeCommand(executable: "/bin/sh", arguments: ["-c", "sleep 30 & echo $! > '\(childFile)'; sleep 30"], environment: [:], timeout: 2))
    let child = (try? String(contentsOfFile: childFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? -1
    var childGone = false
    let until = Date().addingTimeInterval(2)
    while child > 0 && !childGone && Date() < until { childGone = kill(child, 0) != 0; if !childGone { usleep(20_000) } }
    check(timedOut == nil && child > 0 && childGone && Date().timeIntervalSince(t) < 7,
          "a claude run that runs out of time: what it started is gone with it (child \(child))")
    try? FileManager.default.removeItem(atPath: childFile)
    // …but a normal end leaves what it started running (Claude Code's updater, say): only a timeout ends the group
    let ended = AuthRun.system(ClaudeCommand(executable: "/bin/sh", arguments: ["-c", "sleep 20 >/dev/null 2>&1 & echo $! > '\(childFile)'"], environment: [:], timeout: 10))
    let left = (try? String(contentsOfFile: childFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? -1
    let leftRunning = left > 0 && kill(left, 0) == 0
    if left > 0 { kill(left, SIGKILL) }
    check(ended == 0 && leftRunning, "a claude run that ends normally: what it left running is left alone (child \(left))")
    try? FileManager.default.removeItem(atPath: childFile)
    // one that ignores the request to end is killed after the grace
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "trap '' TERM; sleep 10"]
    try? p.run()
    usleep(200_000)
    t = Date()
    AuthRun.stop(p, grace: 0.5)
    check(!p.isRunning && Date().timeIntervalSince(t) < 3, "a process that ignores SIGTERM is killed after the grace")
}

// ============ 8c. the week reset: the gate, the threshold, the command and its script (sample data only) ============
do {
    // the gate on a record's bytes, at a fixed clock: every case of cl_quick's suite and cl_audit's
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let ms = 1_800_000_000_000, hour = 3600 * 1000
    func gb(_ features: String, at: Int? = ms) -> String {
        #"{"cachedGrowthBookFeatures":\#(features)"# + (at.map { #","cachedGrowthBookFeaturesAt":\#($0)"# } ?? "") + "}"
    }
    func flags(_ features: String, at: Int? = ms) -> String {
        #"{"cachedFeatureFlags":\#(features)"# + (at.map { #","cachedFeatureFlagsAt":\#($0)"# } ?? "") + "}"
    }
    let cedarOn = #"{"tengu_cedar_ember":{"enabled":true,"version":1}}"#
    let cases: [(String, String, Bool)] = [
        ("enabled in cachedGrowthBookFeatures", gb(cedarOn), true),
        ("enabled in cachedFeatureFlags, no cachedGrowthBookFeatures (the fallback)", flags(#"{"tengu_cedar_ember":{"enabled":true}}"#), true),
        ("cachedGrowthBookFeatures null: the fallback",
         #"{"cachedGrowthBookFeatures":null,"cachedFeatureFlags":{"tengu_cedar_ember":{"enabled":true}},"cachedFeatureFlagsAt":\#(ms)}"#, true),
        ("other keys beside it", #"{"oauthAccount":{"emailAddress":"x@example.com"},"cachedGrowthBookFeatures":{"a":1,"tengu_cedar_ember":{"enabled":true,"autoContinue":false}},"cachedGrowthBookFeaturesAt":\#(ms)}"#, true),
        ("on in cachedFeatureFlags but cachedGrowthBookFeatures there without it (one object read whole)",
         #"{"cachedGrowthBookFeatures":{"a":1},"cachedGrowthBookFeaturesAt":\#(ms),"cachedFeatureFlags":{"tengu_cedar_ember":{"enabled":true}},"cachedFeatureFlagsAt":\#(ms)}"#, false),
        ("feature absent", gb(#"{"tengu_cedar_halo":false}"#), false),
        ("no feature object at all", #"{"oauthAccount":{}}"#, false),
        ("feature false", gb(#"{"tengu_cedar_ember":false}"#), false),
        ("feature an empty object", gb(#"{"tengu_cedar_ember":{}}"#), false),
        ("enabled false", gb(#"{"tengu_cedar_ember":{"enabled":false}}"#), false),
        ("enabled 1 (not the boolean true)", gb(#"{"tengu_cedar_ember":{"enabled":1}}"#), false),
        ("enabled \"true\" (a string)", gb(#"{"tengu_cedar_ember":{"enabled":"true"}}"#), false),
        ("the feature's value bare true (not an object)", gb(#"{"tengu_cedar_ember":true}"#), false),
        ("features not an object", gb(#""tengu_cedar_ember""#), false),
        ("nifty_lemur on, cedar_ember absent", gb(#"{"tengu_nifty_lemur":{"enabled":true,"version":1}}"#), false),
        ("nifty_lemur on, cedar_ember off", gb(#"{"tengu_nifty_lemur":{"enabled":true},"tengu_cedar_ember":{"enabled":false}}"#), false),
        ("nifty_lemur on in cachedFeatureFlags only", flags(#"{"tengu_nifty_lemur":{"enabled":true}}"#), false),
        ("nifty_lemur on beside cedar_ember on: hidden (a flipped cache would claim the 5-hour reset unasked)",
         gb(#"{"tengu_cedar_ember":{"enabled":true},"tengu_nifty_lemur":{"enabled":true}}"#), false),
        ("nifty_lemur there and off beside cedar_ember on", gb(#"{"tengu_cedar_ember":{"enabled":true},"tengu_nifty_lemur":{"enabled":false,"version":0}}"#), true),
        ("fetched 23 hours ago", gb(cedarOn, at: ms - 23 * hour), true),
        ("fetched 25 hours ago (stale)", gb(cedarOn, at: ms - 25 * hour), false),
        ("4 minutes ahead of the clock", gb(cedarOn, at: ms + 4 * 60 * 1000), true),
        ("6 minutes ahead (from the future)", gb(cedarOn, at: ms + 6 * 60 * 1000), false),
        ("3 hours ahead", gb(cedarOn, at: ms + 3 * hour), false),
        ("no stamp beside the features", gb(cedarOn, at: nil), false),
        ("the other object's stamp (cachedFeatureFlagsAt beside cachedGrowthBookFeatures)",
         #"{"cachedGrowthBookFeatures":\#(cedarOn),"cachedFeatureFlagsAt":\#(ms)}"#, false),
        ("a stamp that is not a number", #"{"cachedGrowthBookFeatures":\#(cedarOn),"cachedGrowthBookFeaturesAt":"now"}"#, false),
        ("a stamp that is a boolean", #"{"cachedGrowthBookFeatures":\#(cedarOn),"cachedGrowthBookFeaturesAt":true}"#, false),
        ("malformed JSON", #"{"cachedGrowthBookFeatures":{"tengu_cedar_ember":{"enabled":true"#, false),
        ("not an object", "[true]", false),
        ("an empty file", "", false),
    ]
    for (name, json, want) in cases {
        let got = WeekReset.flags(inJSON: Data(json.utf8)).map { WeekReset.on($0, now: now) } ?? false
        check(got == want, "week reset gate: \(name): \(want ? "offered" : "not offered")")
    }
    // the last sign-in the app saw land on the folder: the cache from before it is the earlier account's
    let twoHoursOld = WeekReset.flags(inJSON: Data(gb(cedarOn, at: ms - 2 * hour).utf8))!
    check(WeekReset.on(twoHoursOld, now: now) && !WeekReset.on(twoHoursOld, now: now, notBefore: now.addingTimeInterval(-3600))
          && WeekReset.on(twoHoursOld, now: now, notBefore: now.addingTimeInterval(-3 * 3600))
          && !WeekReset.on(twoHoursOld, now: now, notBefore: now.addingTimeInterval(-2 * 3600)),
          "week reset gate: a sign-in after the stamp (or at it): not offered; one before it: offered")
    check(WeekReset.flags(inJSON: Data(gb(cedarOn).utf8)) == WeekReset.Flags(cedar: true, lemur: false, stampMs: Double(ms)),
          "week reset gate: the named keys only (the two features and the chosen object's stamp)")

    // from the folder's record: the kit's bounded read; the default folder's record sits in the home folder
    let h = home + "/reset"
    mkdir(h + "/.claude"); mkdir(h + "/.claude-work"); mkdir(h + "/.claude-dir/.claude.json")
    let fresh = Int(Date().timeIntervalSince1970 * 1000)
    write(h + "/.claude.json", gb(cedarOn, at: fresh))
    write(h + "/.claude-work/.claude.json", gb(#"{"tengu_cedar_ember":{"enabled":false}}"#, at: fresh))
    let def = AuthFolder(path: "~/.claude", home: h), work = AuthFolder(path: "~/.claude-work", home: h)
    check(WeekReset.offered(def) && !WeekReset.offered(work) && !WeekReset.offered(AuthFolder(path: "~/.claude-none", home: h))
          && !WeekReset.offered(AuthFolder(path: "~/.claude-dir", home: h)),
          "week reset gate from a record: the default folder's in the home folder; off, missing or a folder where the file should be: not offered")
    mkdir(h + "/.claude-fifo")
    check(mkfifo(h + "/.claude-fifo/.claude.json", 0o600) == 0, "a FIFO made")
    var t = Date()
    check(!WeekReset.offered(AuthFolder(path: "~/.claude-fifo", home: h)) && Date().timeIntervalSince(t) < 2, "week reset gate: a FIFO, at once: not offered")
    mkdir(h + "/.claude-link"); write(h + "/real.json", gb(cedarOn, at: fresh))
    try? fm.createSymbolicLink(atPath: h + "/.claude-link/.claude.json", withDestinationPath: h + "/real.json")
    check(WeekReset.offered(AuthFolder(path: "~/.claude-link", home: h)), "week reset gate: a link to a plain file (a dotfiles set-up) is followed")
    // the shared gate: read again when the record changes
    let gate = WeekReset.Gate()
    mkdir(h + "/.claude-live")
    let live = AuthFolder(path: "~/.claude-live", home: h)
    write(h + "/.claude-live/.claude.json", gb(cedarOn, at: fresh))
    check(gate.offered(live) && gate.offered(live), "the gate: on, and on again from what it kept")
    write(h + "/.claude-live/.claude.json", gb(#"{"tengu_cedar_ember":{"enabled":false,"version":2}}"#, at: fresh))
    check(!gate.offered(live), "the gate: a record that turns it off is seen")
    write(h + "/.claude-live/.claude.json", gb(#"{"tengu_cedar_ember":{"enabled":true,"version":3}}"#, at: fresh))
    check(gate.offered(live), "...and on again")
    check(!gate.offered(live, now: Date().addingTimeInterval(25 * 3600)) && gate.offered(live),
          "the gate: the same record a day and an hour later says nothing (the age is judged at each look, not kept)")
    // the last sign-in is the app's own, passed in on each look; the kit keeps none
    write(h + "/.claude-live/.claude.json", gb(cedarOn, at: fresh - 2 * hour))
    check(gate.offered(live) && !gate.offered(live, notBefore: Date().addingTimeInterval(-3600))
          && gate.offered(live, notBefore: Date().addingTimeInterval(-3 * 3600)) && gate.offered(live),
          "the gate: a sign-in an hour ago over a cache fetched 2 hours ago: not offered; 3 hours ago: offered; none passed: offered (nothing kept)")
    write(h + "/.claude-live/.claude.json", gb(cedarOn, at: fresh - 30 * 60 * 1000))
    check(gate.offered(live, notBefore: Date().addingTimeInterval(-3600)),
          "...and the cache Claude Code fetched again after the sign-in: offered")
    try? fm.removeItem(atPath: h + "/.claude-live/.claude.json")
    write(h + "/.claude-live/.claude.json", gb(cedarOn, at: fresh))
    check(gate.offered(live), "the gate: the record removed and written again: on again")
    try? fm.removeItem(atPath: h + "/.claude-live/.claude.json")
    check(!gate.offered(live) && gate.flags(live) == nil, "...and the record gone")
    check(WeekReset.flags(record: h + "/.claude-dir/.claude.json") == nil && WeekReset.Gate().flags(AuthFolder(path: "~/.claude-dir", home: h)) == nil
          && WeekReset.Gate().flags(AuthFolder(path: "~/.claude-fifo", home: h)) == nil,
          "the shared gate's reader too: a folder in the record's place, a FIFO: nothing")
    write(h + "/real.json", gb(#"{"tengu_cedar_ember":{"enabled":false,"version":4}}"#, at: fresh))
    check(!gate.offered(AuthFolder(path: "~/.claude-link", home: h)), "the gate: a change behind a link is seen")

    // the threshold: 95 % of the week, or what holds the account back by the week (or a window not said)
    check(!WeekReset.wanted(week: 94, heldBack: nil) && !WeekReset.wanted(week: 94.4, heldBack: nil) && WeekReset.wanted(week: 94.5, heldBack: nil)
          && WeekReset.wanted(week: 94.99, heldBack: nil) && WeekReset.wanted(week: 95, heldBack: nil)
          && WeekReset.wanted(week: 100, heldBack: nil) && WeekReset.threshold == 95,
          "the threshold, as the week reads (rounded): 94 and 94.4 no; 94.5, 94.99, 95 and 100 yes")
    check(!WeekReset.wanted(week: nil, heldBack: nil) && !WeekReset.wanted(week: .nan, heldBack: nil),
          "no week number (or not a number): no")
    let fiveFull = HeldBack(window: .fiveHour, resets: now, refused: false)
    check(!WeekReset.wanted(week: 40, heldBack: fiveFull) && !WeekReset.wanted(week: nil, heldBack: fiveFull),
          "a 5-hour-only full, the week with room: never")
    check(WeekReset.wanted(week: 40, heldBack: HeldBack(window: .week, resets: now, refused: true))
          && WeekReset.wanted(week: nil, heldBack: HeldBack(window: .any, resets: nil, refused: true))
          && WeekReset.wanted(week: 100, heldBack: HeldBack(window: .fiveHour, resets: now, alsoFull: .week, refused: false))
          && WeekReset.wanted(week: nil, heldBack: HeldBack(window: .fiveHour, resets: now, alsoFull: .week, refused: false)),
          "held back by the week, by a window not said, or with the week full beside the 5-hour: yes")
    func display(week: Double?, heldBack: HeldBack?, weekResets: Date? = nil, numbers: Bool = true,
                 sign: ProfileDisplay.SignIn = .ok, key: ProfileDisplay.Key? = nil) -> ProfileDisplay {
        ProfileDisplay(usage: numbers ? Usage(fiveHour: 10, weekly: week, weeklyResets: weekResets, fetchedAt: now, source: "sample") : nil,
                       none: numbers ? nil : .notRead, readAt: now, tier: .fresh, full: nil, lamp: true, key: key, line: nil, clash: nil,
                       split: nil, sign: sign, otherAccount: false, heldBack: heldBack)
    }
    let weekHeld = HeldBack(window: .week, resets: now, refused: false)
    check(WeekReset.wanted(display(week: 96, heldBack: nil), now: now) && !WeekReset.wanted(display(week: 90, heldBack: fiveFull), now: now)
          && WeekReset.wanted(display(week: 50, heldBack: weekHeld), now: now) && WeekReset.wanted(display(week: 94.6, heldBack: nil), now: now),
          "the threshold from a display value: the same rule")
    check(!WeekReset.wanted(display(week: nil, heldBack: weekHeld, numbers: false), now: now)
          && !WeekReset.wanted(display(week: 100, heldBack: weekHeld, sign: .expired), now: now)
          && !WeekReset.wanted(display(week: 100, heldBack: weekHeld, key: .logIn), now: now),
          "never with no numbers to show (a hold alone isn't enough), signed out, expired or a sign-in to fix")
    check(!WeekReset.wanted(display(week: 100, heldBack: nil, weekResets: now.addingTimeInterval(-60)), now: now)
          && WeekReset.wanted(display(week: 100, heldBack: nil, weekResets: now.addingTimeInterval(3600)), now: now),
          "the week as it stands now: a full week whose reset has passed has no percent (no); one still ahead (yes)")

    // the command and the script
    check(WeekReset.command == "/limit-reset weekly" && WeekReset.arguments == ["/limit-reset weekly"], "the command: the weekly reset's own, never a bare /limit-reset")
    let other = AuthFolder(path: h + "/.claude-work", home: h)
    let mark = URL(fileURLWithPath: h + "/reset.done")
    let lines = WeekReset.scriptLines(claude: "/opt/sample/bin/claude", folder: other, endMark: mark)
    check(lines == ["#!/bin/zsh -l", "cd ~", "unset " + AuthFolder.providerVariables.joined(separator: " "),
                    "export CLAUDE_CONFIG_DIR='\(other.path)'",
                    "d=\"$CLAUDE_CONFIG_DIR\"; while [ \"$d\" != \"${d%/}\" ] && [ \"$d\" != / ]; do d=\"${d%/}\"; done",
                    "[ -d \"$d\" ] && [ ! -L \"$d\" ] || { print -r -- '\(other.path) isn't there any more; nothing started.'; exit 1; }"
                        .replacingOccurrences(of: "isn't", with: "isn'\\''t"),
                    "'/opt/sample/bin/claude' '/limit-reset weekly'", ": > '\(mark.path)'"],
          "the script for another folder: home, the provider variables unset, its folder set and checked again, the command, the end mark: \(lines)")
    let defLines = WeekReset.scriptLines(claude: "/opt/sample/bin/claude", folder: def, removesItself: true, title: "Week reset for ~/.claude")
    check(defLines == ["#!/bin/zsh -l", "rm -f -- \"$0\"", "cd ~", "unset " + AuthFolder.providerVariables.joined(separator: " "),
                       "unset CLAUDE_CONFIG_DIR", "print -r -- 'Week reset for ~/.claude'", "'/opt/sample/bin/claude' '/limit-reset weekly'"],
          "the script for the default folder: CLAUDE_CONFIG_DIR unset, no end mark asked; removes itself and prints the app's title")
    // the script run with zsh and a stand-in claude: what it ran with, the end mark after; a folder gone: nothing run
    let seen = h + "/reset-seen.txt"
    let stand = h + "/claude-stand-in"
    write(stand, "#!/bin/sh\nprintf '%s\\n' \"$*\" \"${CLAUDE_CONFIG_DIR-unset}\" \"${ANTHROPIC_API_KEY-unset}\" \"$(pwd)\" > '\(seen)'\n")
    chmod(stand, 0o755)
    let script = URL(fileURLWithPath: h + "/reset.command")
    check(WeekReset.writeScript(claude: stand, folder: other, to: script, endMark: mark), "the script is written")
    var st = stat()
    check(lstat(script.path, &st) == 0 && st.st_mode & 0o777 == 0o700, "owner only (0700)")
    let printed = h + "/reset-printed.txt"
    func runScript(_ url: URL) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [url.path]
        p.environment = ["HOME": h, "PATH": "/usr/bin:/bin", "ANTHROPIC_API_KEY": "made-up", "CLAUDE_CONFIG_DIR": "/elsewhere"]
        fm.createFile(atPath: printed, contents: Data())
        p.standardOutput = FileHandle(forWritingAtPath: printed); p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
    t = Date()
    let status = runScript(script)
    let ran = ((try? String(contentsOfFile: seen, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    check(status == 0 && ran == ["/limit-reset weekly", other.path, "unset", h] && fm.fileExists(atPath: mark.path) && Date().timeIntervalSince(t) < 10,
          "run: claude with the weekly command, the folder set, the key unset, from home; the end mark made after: \(ran)")
    try? fm.removeItem(atPath: seen); try? fm.removeItem(atPath: mark.path)
    let gone = AuthFolder(path: h + "/.claude-gone", home: h)
    check(WeekReset.writeScript(claude: stand, folder: gone, to: script, endMark: mark) && runScript(script) == 1
          && !fm.fileExists(atPath: seen) && !fm.fileExists(atPath: mark.path) && !fm.fileExists(atPath: gone.path),
          "run: the folder gone as it runs: nothing started, no end mark, the folder never made")
    try? fm.createSymbolicLink(atPath: h + "/script-link.command", withDestinationPath: h + "/elsewhere.command")
    check(!WeekReset.writeScript(claude: stand, folder: other, to: URL(fileURLWithPath: h + "/no-such-dir/x.command"))
          && WeekReset.writeScript(claude: stand, folder: other, to: URL(fileURLWithPath: h + "/script-link.command"))
          && !fm.fileExists(atPath: h + "/elsewhere.command"),
          "never through a link (one there is replaced, its target untouched); a folder that isn't there: not written")
    // a folder that is a link, spelled with a trailing slash or not: nothing started ([ -L "link/" ] would follow it)
    try? fm.createSymbolicLink(atPath: h + "/.claude-linkdir", withDestinationPath: h + "/.claude-work")
    for spelled in [h + "/.claude-linkdir", h + "/.claude-linkdir/", h + "/.claude-linkdir//"] {
        try? fm.removeItem(atPath: seen); try? fm.removeItem(atPath: mark.path)
        let linked = AuthFolder(path: spelled, home: h)
        check(WeekReset.writeScript(claude: stand, folder: linked, to: script, endMark: mark) && runScript(script) == 1
              && !fm.fileExists(atPath: seen) && !fm.fileExists(atPath: mark.path),
              "run: the folder a link (\(spelled.hasSuffix("/") ? "with" : "without") a trailing slash): nothing started, no end mark")
    }
    try? fm.removeItem(atPath: seen)
    check(WeekReset.writeScript(claude: stand, folder: AuthFolder(path: h + "/.claude-work/", home: h), to: script) && runScript(script) == 0
          && fm.fileExists(atPath: seen), "run: a real folder spelled with a trailing slash still runs")
    // hostile names: a folder, a title, a shown name and a mark path with spaces, quotes, a newline, $(…) and `…` are taken
    // as they are, never run; CLAUDE_CONFIG_DIR arrives byte for byte
    let hostile = h + "/a b\n\"c'$(touch PWNED)`touch PWNED2`"
    mkdir(hostile)
    let cfg = h + "/reset-cfg.bin"
    let exact = h + "/claude-exact"
    write(exact, "#!/bin/sh\nprintf '%s' \"$CLAUDE_CONFIG_DIR\" > '\(cfg)'\n")
    chmod(exact, 0o755)
    mkdir(h + "/end mark dir")
    let spaced = URL(fileURLWithPath: h + "/end mark dir/re set 'x' $(touch PWNED4).done")
    let title = "Week reset for \"it's\" $(touch PWNED3) `touch PWNED5`"
    check(WeekReset.writeScript(claude: exact, folder: AuthFolder(path: hostile, home: h), to: script, endMark: spaced, title: title)
          && runScript(script) == 0,
          "run: a hostile folder, title and mark path: it runs")
    let pwned = ["PWNED", "PWNED2", "PWNED3", "PWNED4", "PWNED5"].filter { fm.fileExists(atPath: h + "/" + $0) }
    check((try? Data(contentsOf: URL(fileURLWithPath: cfg))) == Data(hostile.utf8) && pwned.isEmpty
          && fm.fileExists(atPath: spaced.path)
          && ((try? String(contentsOfFile: printed, encoding: .utf8)) ?? "") == title + "\n",
          "run: CLAUDE_CONFIG_DIR byte for byte, the title printed as it is, the mark made at its path, nothing run from them: \(pwned)")
    let goneHostile = AuthFolder(path: h + "/gone $(touch PWNED6)", home: h)
    let shownHostile = "~/gone \"it's\" $(touch PWNED7)"
    check(WeekReset.writeScript(claude: exact, folder: goneHostile, to: script, endMark: spaced, shown: shownHostile) && runScript(script) == 1
          && ((try? String(contentsOfFile: printed, encoding: .utf8)) ?? "") == WeekReset.goneWords(shownHostile) + "\n"
          && !fm.fileExists(atPath: h + "/PWNED6") && !fm.fileExists(atPath: h + "/PWNED7"),
          "run: a hostile shown name in the folder-gone line, printed as it is, nothing run")
}

// ============ 8b. SignInScript.write: whole or not at all, renamed into place, nothing written when identical ============
do {
    let d = home + "/script-write"
    try? fm.removeItem(atPath: d); mkdir(d)
    let f = d + "/helper", url = URL(fileURLWithPath: f)
    func attrs(_ p: String) -> (ino: UInt64, mode: Int, mtime: Date)? {
        var st = stat(); guard lstat(p, &st) == 0 else { return nil }
        return (UInt64(st.st_ino), Int(st.st_mode & 0o7777), Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9))
    }
    func leftovers() -> [String] { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0 != "helper" && $0 != "other" && $0 != "target" && $0 != "link" && $0 != "hard" && $0 != "ro" } }
    let one = Data("#!/bin/zsh\necho one\n".utf8), two = Data("#!/bin/zsh\necho two\n".utf8)

    check(SignInScript.write(one, to: url) && fm.contents(atPath: f) == one && attrs(f)?.mode == 0o700 && leftovers().isEmpty, "write: a new file, 0700, whole, no temp left")
    let a1 = attrs(f)
    Thread.sleep(forTimeInterval: 0.05)
    check(SignInScript.write(one, to: url) && attrs(f)?.ino == a1?.ino && attrs(f)?.mtime == a1?.mtime && leftovers().isEmpty,
          "write: the same bytes again: nothing written (same file, same time)")
    // a reader that already has the old file open keeps the old bytes; the path gets the new file (another inode)
    let old = FileHandle(forReadingAtPath: f)
    check(SignInScript.write(two, to: url) && fm.contents(atPath: f) == two && attrs(f)?.ino != a1?.ino && attrs(f)?.mode == 0o700 && leftovers().isEmpty,
          "write: other bytes: the new file renamed into place, owner only, no temp left")
    check((try? old?.readToEnd()) == one, "write: a reader holding the old file still reads the old bytes whole")
    try? old?.close()
    // the same bytes with the wrong mode, or another name for the file: rewritten as a new file with the right mode
    chmod(f, 0o644)
    check(SignInScript.write(two, to: url) && attrs(f)?.mode == 0o700 && fm.contents(atPath: f) == two, "write: the same bytes with another mode: made again, 0700")
    try? fm.removeItem(atPath: d + "/hard"); link(f, d + "/hard")
    check(SignInScript.write(two, to: url) && fm.contents(atPath: d + "/hard") == two && attrs(f)?.ino != attrs(d + "/hard")?.ino, "write: a file with another name: a file of its own")
    try? fm.removeItem(atPath: d + "/hard")
    // a read-only file (0600 asked for a file that is only read)
    check(SignInScript.write(one, to: url, mode: 0o600) && attrs(f)?.mode == 0o600 && SignInScript.write(one, to: url, mode: 0o600) && attrs(f)?.mode == 0o600, "write: mode 0600 asked for is 0600")
    // a link in the place: replaced, its target untouched
    try? fm.removeItem(atPath: d + "/target"); write(d + "/target", "target\n")
    try? fm.removeItem(atPath: d + "/link"); try? fm.createSymbolicLink(atPath: d + "/link", withDestinationPath: d + "/target")
    check(SignInScript.write(one, to: URL(fileURLWithPath: d + "/link")) && attrs(d + "/link")?.mode == 0o700 && ((try? fm.destinationOfSymbolicLink(atPath: d + "/link")) == nil)
          && (try? String(contentsOfFile: d + "/target", encoding: .utf8)) == "target\n", "write: a link in the place is replaced, its target untouched")
    // refusals: no folder, a folder that can't be written to; nothing left behind
    check(!SignInScript.write(one, to: URL(fileURLWithPath: d + "/no-such/x")), "write: a folder that isn't there: false")
    mkdir(d + "/ro"); chmod(d + "/ro", 0o500)
    check(!SignInScript.write(one, to: URL(fileURLWithPath: d + "/ro/x")) && ((try? fm.contentsOfDirectory(atPath: d + "/ro")) ?? []).isEmpty, "write: a folder that can't be written to: false, nothing left")
    chmod(d + "/ro", 0o700)

    // never half written: a reader loop sees one of the two whole contents every time, while a writer swaps them
    let big1 = Data(repeating: 0x41, count: 600_000), big2 = Data(repeating: 0x42, count: 900_000)
    let bf = d + "/other"
    _ = SignInScript.write(big1, to: URL(fileURLWithPath: bf))
    let stop = NSLock(); var done = false
    var torn = 0, reads = 0, missing = 0
    let reader = Thread {
        while true {
            stop.lock(); let fin = done; stop.unlock()
            if fin { break }
            if let c = fm.contents(atPath: bf) { reads += 1; if c != big1 && c != big2 { torn += 1 } } else { missing += 1 }
        }
    }
    reader.start()
    var okAll = true
    for i in 0..<150 { okAll = SignInScript.write(i % 2 == 0 ? big2 : big1, to: URL(fileURLWithPath: bf)) && okAll }
    stop.lock(); done = true; stop.unlock()
    Thread.sleep(forTimeInterval: 0.2)
    check(okAll && torn == 0 && missing == 0 && reads > 0, "write: 150 rewrites under a reader: always a whole file (\(reads) reads, \(torn) torn, \(missing) missing)")
    // two writers on one path: every write succeeds, the end is one whole content, no temp left
    let g = DispatchGroup(); var results = [Bool](repeating: true, count: 2); let rl = NSLock()
    for w in 0..<2 {
        DispatchQueue.global().async(group: g) {
            var ok = true
            for _ in 0..<100 { ok = SignInScript.write(w == 0 ? big1 : big2, to: URL(fileURLWithPath: bf)) && ok }
            rl.lock(); results[w] = ok; rl.unlock()
        }
    }
    g.wait()
    let end = fm.contents(atPath: bf)
    check(results == [true, true] && (end == big1 || end == big2) && leftovers().isEmpty, "write: two writers on one file: every write done, one whole content at the end, no temp left: \(leftovers())")
}

// ============ 9. lint: Auth/ stays shareable, never logs, never reads or writes the Keychain; Core/ never imports it ============
do {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let auth = repo.appendingPathComponent("Auth")
    let files = ((try? fm.contentsOfDirectory(atPath: auth.path)) ?? []).filter { $0.hasSuffix(".swift") }
    check(files.count >= 5, "Auth/'s sources found: \(files)")
    for f in files {
        let s = (try? String(contentsOf: auth.appendingPathComponent(f), encoding: .utf8)) ?? ""
        let imports = s.split(separator: "\n").filter { $0.hasPrefix("import ") }.map { String($0.dropFirst(7)) }
        check(Set(imports).isSubset(of: ["Foundation", "CryptoKit", "ProfileCore", "Runs", "os"]),
              "\(f): imports only Foundation, CryptoKit, os (its lock), ProfileCore and Runs (the one runner): \(imports)")
        check(!s.contains("URLSession") && !s.contains("import Network"), "\(f): asks nothing of the network")
        check(!s.contains("Process()"), "\(f): starts no process of its own (Runs' Runner does)")
        for bad in ["print(", "NSLog", "Logger(", "os_log", "debugPrint", "dump("] { check(!s.contains(bad), "\(f): never logs or prints (\(bad))") }
        for bad in ["add-generic-password", "delete-generic-password", "SecItemAdd", "SecItemUpdate", "SecItemDelete"] {
            check(!s.contains(bad), "\(f): never writes the Keychain (\(bad))")
        }
        // ClaudeAuth keeps nothing of its own in the preferences: the one use is ClaudeSignIn's look at (and removal from)
        // Terminal's kept window profiles, in Terminal's own domain, through the preferences system
        let defaults = s.components(separatedBy: "UserDefaults").count - 1
        if f == "ClaudeSignIn.swift" {
            check(defaults == s.components(separatedBy: "UserDefaults(suiteName: \"com.apple.Terminal\")").count - 1,
                  "\(f): its only use of the preferences is Terminal's own domain (com.apple.Terminal)")
        } else {
            check(defaults == 0, "\(f): keeps nothing in the preferences (UserDefaults)")
        }
        // D4: ClaudeAuth answers "Claude Code's account" and declares nothing named plainly "in use" (that word is for an
        // app's own question, the one its rows tick): no type, function, property, enum case or extension member, at any
        // access level. ClaudeAuth only: ProfileCore's older Headline.Owner.inUse is outside this lint. Tuple labels aren't
        // declarations (TerminalProfiles' `inUse`: the window settings Terminal itself names as its default or startup ones,
        // not an account).
        let declaration = try! NSRegularExpression(pattern: #"\b(case|func|var|let|struct|enum|class|protocol|typealias|actor)\s+`?(\w+)"#)
        for line in s.split(separator: "\n").map(String.init) {
            let code = line.components(separatedBy: "//")[0]
            var names = declaration.matches(in: code, range: NSRange(code.startIndex..., in: code)).map {
                (code as NSString).substring(with: $0.range(at: 2))
            }
            // every name of an enum's case list ("case a, b(X), c")
            if let r = code.range(of: #"^\s*(public\s+)?(indirect\s+)?case\s+[A-Za-z_`]"#, options: .regularExpression) {
                let list = code[code.index(before: r.upperBound)...].replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
                names += list.split(separator: ",").map { $0.split(separator: "=")[0].trimmingCharacters(in: CharacterSet(charactersIn: " `")) }
            }
            for name in names { check(!name.lowercased().contains("inuse"), "\(f): nothing declared plainly \"in use\": \(name)") }
        }
        // the kit never reads the Keychain: an app that does passes its own StoredSignInReader
        for bad in ["KeychainSignIn", "/usr/bin/security", "find-generic-password", "SecItem", "SecKeychain", "import Security"] {
            check(!s.contains(bad), "\(f): no Keychain read in the kit (\(bad))")
        }
    }
    let core = repo.appendingPathComponent("Core")
    for f in ((try? fm.contentsOfDirectory(atPath: core.path)) ?? []).filter({ $0.hasSuffix(".swift") }) {
        let s = (try? String(contentsOf: core.appendingPathComponent(f), encoding: .utf8)) ?? ""
        check(!s.contains("import ClaudeAuth") && !s.contains("import Security"), "Core/\(f): never imports ClaudeAuth or Security")
    }
}

print("auth: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
