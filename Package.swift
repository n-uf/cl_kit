// swift-tools-version: 6.0
// cl_kit as a SwiftPM package: the same source folders scripts/modules.sh builds with swiftc, one library per module.
//
// Apps use it by path (their vendored copy, or a checkout named by CL_KIT_LOCAL): see README.md. No target here has
// `unsafeFlags` (a package with them can't be a dependency by version), so the one flag that needs a command line,
// `-application-extension`, is passed by tools/package-mac.sh, which also proves the three extension-safe modules with it.
//
// ProfileCore and SafeFS also build on Linux; everything else is macOS only.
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
    module("AppLifecycle", "Lifecycle", ["SafeFS"]),
    module("AddressPrivacy", "Privacy", linked: ["AppKit", "SwiftUI", "CoreImage", "Combine"]),
    module("MenuRows", "MenuRows", ["AddressPrivacy"], linked: ["AppKit"]),
    tests("Runs"),
    tests("ClaudeAuth"),
    tests("ClaudeHooks", ["ClaudeAuth"]),
    tests("AppLifecycle"),
    tests("AddressPrivacy"),
    tests("MenuRows", ["AddressPrivacy"]),
]
#endif

let package = Package(
    name: "cl_kit",
    platforms: [.macOS(.v13)],
    products: targets.filter { $0.type == .regular }.map { .library(name: $0.name, type: .static, targets: [$0.name]) },
    targets: targets,
    swiftLanguageModes: [.v6]
)
