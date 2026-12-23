import Foundation
import Testing
@testable import ClaudeAuth

private func account(_ n: Int, org: Int? = 1) -> SignedInAccount {
    SignedInAccount(accountID: "id-\(n)", email: "a\(n)@example.com", organizationID: org.map { "org-\($0)" }, origin: .server)
}

@Suite struct AccountSwitcherTests {
    typealias Goal = AccountSwitcher.Goal

    @Test func aSwitchFromStartToEnd() {
        var s = AccountSwitcher()
        let goal = Goal(profile: "work", kind: .to(account(2)), from: account(1)), t = s.begin(goal)
        #expect(s.isSwitching("work") && !s.isSwitching("home") && s.active?.state == nil && goal.wanted == account(2))
        #expect(s.moved(to: .opening, t) && s.active?.state == .opening && s.moved(to: .waitingForBrowser, t))
        #expect(s.moved(to: .opening, t) && s.active?.state == .waitingForBrowser, "never back to opening")
        #expect(s.finish(.signedIn(account(2)), t) == .reached(account(2)) && s.active == nil)
        #expect(s.ended["work"]?.result == .reached(account(2)) && s.ended["work"]?.goal == goal)
        s.dismiss("work")
        #expect(s.ended.isEmpty)
    }

    @Test func whatEachOutcomeMeans() {
        func result(_ o: ClaudeSignIn.Outcome, _ k: Goal.Kind, from: SignedInAccount? = account(1)) -> AccountSwitcher.Result {
            AccountSwitcher.result(o, Goal(profile: "p", kind: k, from: from))
        }
        let to = Goal.Kind.to(account(2))
        #expect(result(.signedIn(account(2)), .add) == .added(account(2)) && result(.signedIn(account(1)), .add) == .sameAccount(account(1)))
        #expect(result(.signedIn(account(1, org: 2)), .add) == .added(account(1, org: 2)), "another seat of the account is another account")
        #expect(result(.signedIn(account(1, org: nil)), .add) == .unverified(account(1, org: nil)), "a seat not known is neither")
        #expect(result(.signedIn(account(1)), .add, from: nil) == .added(account(1)))
        #expect(result(.signedIn(account(1)), .again(account(1))) == .reached(account(1)))
        #expect(result(.wrongAccount(signedIn: account(3), wanted: account(2)), to) == .wrongAccount(account(3)))
        #expect(result(.unverified(account(2)), to) == .unverified(account(2)) && result(.declined, to) == .declined && result(.timedOut, to) == .timedOut)
        #expect(result(.stopped, to) == .stopped && result(.failed(.locked), to) == .failed(.locked))
        #expect(AccountSwitcher.Result.unverified(account(2)).mayHaveChanged && !AccountSwitcher.Result.unverified(account(2)).succeeded)
    }

    @Test func aSecondSwitchReplacesTheFirst() {
        var s = AccountSwitcher()
        let first = s.begin(Goal(profile: "work", kind: .add)), second = s.begin(Goal(profile: "home", kind: .add))
        #expect(s.ended["work"]?.result == .replaced && s.isSwitching("home"))
        // the first one's sign-in, ended by the second's, still says so
        #expect(s.finish(.stopped, first) == nil && s.ended["work"]?.result == .replaced && s.isSwitching("home"))
        #expect(s.finish(.signedIn(account(5)), second) == .added(account(5)))
    }

    /// Any words in any order, late and repeated: only the switch under way hears its own, the generation only grows, and what a
    /// switch came to is written once.
    @Test func lateWordsChangeNothing() {
        var g = SystemRandomNumberGenerator()
        let profiles = ["a", "b", "c"]
        for _ in 0..<300 {
            var s = AccountSwitcher(), tickets: [AccountSwitcher.Ticket] = [], open: AccountSwitcher.Ticket?, last: UInt64 = 0
            for _ in 0..<60 {
                let before = s, t = tickets.randomElement(using: &g)
                switch Int.random(in: 0..<6, using: &g) {
                case 0:
                    let new = s.begin(Goal(profile: profiles.randomElement(using: &g)!, kind: .add))
                    #expect(!tickets.contains(new))
                    tickets.append(new); open = new
                case 1:
                    guard let t else { continue }
                    let heard = s.moved(to: Bool.random(using: &g) ? .opening : .waitingForBrowser, t)
                    #expect(heard == (t == open))
                    if !heard { #expect(s == before) }
                case 2:
                    guard let t else { continue }
                    let r = s.finish([.signedIn(account(1)), .declined, .timedOut, .stopped].randomElement(using: &g)!, t)
                    #expect((r != nil) == (t == open))
                    if t == open { open = nil } else { #expect(s == before) }
                case 3:
                    guard let t else { continue }
                    #expect((s.stop(t) != nil) == (t == open))
                    if t == open { open = nil } else { #expect(s == before) }
                case 4:
                    let p = profiles.randomElement(using: &g)!
                    if s.isSwitching(p) { open = nil }
                    s.forget(p)
                    #expect(!s.isSwitching(p) && s.ended[p] == nil)
                default: s.dismiss(profiles.randomElement(using: &g)!)
                }
                #expect(s.active?.ticket == open && s.generation >= last)
                if s.active != before.active, s.active?.ticket != before.active?.ticket { #expect(s.generation > last) }
                last = s.generation
            }
        }
    }
}

@Suite struct SignInMetadataTests {
    @Test func takesAHashAndNothingElse() {
        #expect(SignInMetadata(keyHash8: "0123abcd", expiresAt: nil, plan: "max")?.keyHash8 == "0123abcd")
        for bad in ["", "0123abc", "0123abcde", "0123ABCD", "0123abcg", "sk-ant-x", "٠١٢٣٤٥٦٧"] { #expect(SignInMetadata(keyHash8: bad, expiresAt: nil, plan: nil) == nil) }
        let t = Date(timeIntervalSince1970: 1_800_000_000), m = SignInMetadata(keyHash8: AuthFolder.sha8("made up"), expiresAt: t, plan: nil)
        #expect(m?.expired(at: t.addingTimeInterval(-1)) == false && m?.expired(at: t) == true)
    }
}
