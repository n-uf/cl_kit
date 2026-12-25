// swift-tools-version: 6.0
// cl_kit as a SwiftPM package: the same source folders scripts/modules.sh builds with swiftc, one library per module.
//
// Apps use it by path (their vendored copy, or a checkout named by CL_KIT_LOCAL): see README.md. No target here has
// `unsafeFlags` (a package with them can't be a dependency by version), so the one flag that needs a command line,
// `-application-extension`, is passed by tools/package-mac.sh, which also proves the three extension-safe modules with it.
//
// ProfileCore and SafeFS also build on Linux; everything else is macOS only.
//
// AgentUsageExchange and AgentUsageDirect call agent-usage's C library, and are compiled against copies of its headers (CAgentUsageV2,
// CAgentUsageDirect). The library itself isn't here, and nothing here names it: a static library is only looked at when a program is
// linked, so `swift build` needs none, and an app's own link picks the one it may have (README ▸ agent-usage's library). Their tests
// are programs, so they are in the package only when AGENT_USAGE_LOCAL is set: tools/agent-usage.sh test sets it and hands the linker
// the folder, which a manifest may not.
import PackageDescription

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]

/// A module in a folder of its own at the top of the repository.
func module(_ name: String, _ folder: String, _ needs: [String] = [], linked: [String] = []) -> Target {
    .target(name: name, dependencies: needs.map { .byName(name: $0) }, path: folder, exclude: ["README.md"], swiftSettings: strict,
            linkerSettings: linked.map { .linkedFramework($0, .when(platforms: [.macOS])) })
}

func tests(_ name: String, _ more: [String] = []) -> Target {
    .testTarget(name: name + "Tests", dependencies: ([name] + more).map { .byName(name: $0) }, path: "Tests/\(name)Tests", swiftSettings: strict)
}

/// A C library's headers and their module map, nothing to compile: what Swift needs to call it.
func headers(_ name: String) -> Target { .systemLibrary(name: name, path: name) }

/// Tests that run a variant of agent-usage's library ("minimal", "consumer"), each linked with that one alone.
func tests(_ name: String, _ more: [String], library variant: String) -> Target {
    let t = tests(name, more)
    t.linkerSettings = [.linkedLibrary("agent_usage-mac-" + variant)]
    return t
}

var targets: [Target] = [
    module("ProfileCore", "Core"),
    module("SafeFS", "SafeFS"),
    tests("ProfileCore"),
    tests("SafeFS"),
]
#if os(macOS)
targets += [
    module("Runs", "Run"),
    module("ClaudeAuth", "Auth", ["ProfileCore", "Runs"]),
    module("ClaudeHooks", "Hooks", ["ClaudeAuth", "Runs", "SafeFS"]),
    module("AppLifecycle", "Lifecycle", ["SafeFS", "SafeNet"]),
    module("SafeNet", "Net"),
    module("AddressPrivacy", "Privacy", linked: ["AppKit", "SwiftUI", "CoreImage", "Combine"]),
    module("MenuRows", "MenuRows", ["AddressPrivacy"], linked: ["AppKit"]),
    headers("CAgentUsageV2"),
    module("AgentUsageExchange", "Exchange", ["CAgentUsageV2", "ProfileCore", "SafeFS", "AppLifecycle"]),
    headers("CAgentUsageDirect"),
    module("AgentUsageDirect", "Direct", ["CAgentUsageDirect", "AgentUsageExchange", "ProfileCore", "SafeFS", "ClaudeAuth", "AppLifecycle"]),
    tests("Runs"),
    tests("ClaudeAuth"),
    tests("ClaudeHooks", ["ClaudeAuth"]),
    tests("AppLifecycle"),
    tests("SafeNet"),
    tests("AddressPrivacy"),
    tests("MenuRows", ["AddressPrivacy"]),
]
if Context.environment["AGENT_USAGE_LOCAL"]?.isEmpty == false {
    targets += [
        tests("AgentUsageExchange", ["CAgentUsageV2", "ProfileCore", "SafeFS", "ClaudeAuth", "AppLifecycle"], library: "minimal"),
        tests("AgentUsageDirect", ["AgentUsageExchange", "ProfileCore", "ClaudeAuth", "AppLifecycle"], library: "consumer"),
    ]
}
#endif

let package = Package(
    name: "cl_kit",
    platforms: [.macOS(.v13)],
    products: targets.filter { $0.type == .regular }.map { .library(name: $0.name, type: .static, targets: [$0.name]) },
    targets: targets,
    swiftLanguageModes: [.v6]
)
