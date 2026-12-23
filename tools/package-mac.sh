#!/usr/bin/env bash
# The one place that passes the compiler and linker flags a package manifest may not hold (a library with `unsafeFlags` can't
# be a dependency by version), for every app that uses these packages by path.
#
#   package-mac.sh flags app|extension       prints `swift build`'s arguments for a release: an app's binary, or an app extension's
#   package-mac.sh extensions [MODULE...]    proves that modules may be linked into an app extension (default: ProfileCore, SafeFS,
#                                            AddressPrivacy); 1 when one may not
#
# `extensions` proves it four ways, each module by itself where that applies:
#   1. swiftc -application-extension, Swift 6, on the module's own sources;
#   2. swift build -Xswiftc -application-extension of a package that uses cl_kit by path and calls each module;
#   3. that package linked as a loadable bundle the linker treats as an extension's (-application_extension, its warnings fatal);
#   4. the control: the same package with one call to a function that extensions may not use must fail, on that call, or the flag
#      never reached the compiler and 2 proves nothing.
# Everything is made in a temporary folder and removed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
kit="$(cd "$here/.." && pwd)"
work=""
usage() { sed -n '/^#   package-mac.sh/p' "$0" | cut -c5- >&2; exit 64; }

flags() {
  case "${1:-}" in
    app) printf '%s\n' -c release -Xswiftc -wmo -Xlinker -dead_strip -Xlinker -dead_strip_dylibs ;;
    extension) printf '%s\n' -c release -Xswiftc -wmo -Xswiftc -application-extension -Xlinker -application_extension -Xlinker -dead_strip -Xlinker -dead_strip_dylibs ;;
    *) usage ;;
  esac
}

# what a package that uses the module calls of it
calls() {
  case "$1" in
    ProfileCore) echo 'public func useProfileCore() -> String { ExactDecimal("0.070")!.text + SurfaceSnapshot(asOf: Date(), maxAge: 60, meters: []).degraded(at: Date()).asOf.description }' ;;
    SafeFS) echo 'public func useSafeFS() throws -> Data { try Folder(TempFolder.path()).read("x", max: 1) }' ;;
    AddressPrivacy) echo '@MainActor public func useAddressPrivacy() -> some View { BlurredAddress(address: "wu@example.com", revealTrigger: .hover, privacy: AddressPrivacy(blur: true)) }' ;;
    *) echo "// $1: imported only" ;;
  esac
}

extensions() {
  local modules=("$@") m red=0 log
  [ "${#modules[@]}" -gt 0 ] || modules=(ProfileCore SafeFS AddressPrivacy)
  . "$kit/scripts/modules.sh"
  work="$(mktemp -d "${TMPDIR:-/tmp}/cl_kit-extensions.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  log="$work/log"
  swiftc --version 2>/dev/null | head -1

  for m in "${modules[@]}"; do
    local dir srcs=() f
    case "$m" in ProfileCore) dir=Core ;; Runs) dir=Run ;; ClaudeAuth) dir=Auth ;; ClaudeHooks) dir=Hooks ;; AppLifecycle) dir=Lifecycle ;; AddressPrivacy) dir=Privacy ;; *) dir="$m" ;; esac
    while IFS= read -r f; do srcs+=("$f"); done < <(kit_sources "$dir")
    [ "${#srcs[@]}" -gt 0 ] || { echo "no module $m" >&2; exit 64; }
    if swiftc -swift-version 6 -parse-as-library -target "$kit_target" -warnings-as-errors -application-extension -module-name "$m" \
        -emit-library -static -o "$work/lib$m.a" "${srcs[@]}" > "$log" 2>&1; then echo "PASS 1 swiftc -application-extension: $m (${#srcs[@]} files)"
    else echo "FAIL 1 swiftc -application-extension: $m"; cat "$log"; red=1; fi
  done

  # a package beside, with cl_kit by path, as README ▸ Build has it
  mkdir -p "$work/spike/Sources/Spike"
  {
    echo '// swift-tools-version: 6.0'
    echo 'import PackageDescription'
    echo "let package = Package(name: \"Spike\", platforms: [.macOS(.v13)], products: [.library(name: \"Spike\", type: .dynamic, targets: [\"Spike\"])],"
    echo "    dependencies: [.package(name: \"cl_kit\", path: \"$kit\")],"
    echo "    targets: [.target(name: \"Spike\", dependencies: ["
    for m in "${modules[@]}"; do echo "        .product(name: \"$m\", package: \"cl_kit\"),"; done
    echo '    ])], swiftLanguageModes: [.v6])'
  } > "$work/spike/Package.swift"
  {
    echo 'import Foundation'
    for m in "${modules[@]}"; do echo "import $m"; done
    case " ${modules[*]} " in *" AddressPrivacy "*) echo 'import SwiftUI' ;; esac
    for m in "${modules[@]}"; do calls "$m"; done
  } > "$work/spike/Sources/Spike/Spike.swift"
  spike() { swift build --package-path "$work/spike" --scratch-path "$work/build" -Xswiftc -application-extension "$@" > "$log" 2>&1; }

  if spike; then echo "PASS 2 swift build -Xswiftc -application-extension, cl_kit by path: ${modules[*]}"
  else echo "FAIL 2 swift build -Xswiftc -application-extension"; tail -40 "$log"; red=1; fi

  if spike -Xlinker -application_extension -Xlinker -fatal_warnings; then echo "PASS 3 linked as an extension's code: $(basename "$(find "$work/build/" -name 'libSpike.dylib' | head -1)")"
  else echo "FAIL 3 linked as an extension's code"; tail -40 "$log"; red=1; fi

  cat >> "$work/spike/Sources/Spike/Spike.swift" <<'SWIFT'
@available(macOSApplicationExtension, unavailable) func notForExtensions() {}
public func control() { notForExtensions() }
SWIFT
  if spike; then echo "FAIL 4 the control: a call extensions may not make was accepted, so the flag didn't reach the compiler"; red=1
  elif grep -q "'notForExtensions()' is unavailable in application extensions" "$log"; then echo "PASS 4 the control: a call extensions may not make is refused"
  else echo "FAIL 4 the control failed for another reason"; tail -40 "$log"; red=1; fi

  [ "$red" = 0 ] && echo "extensions: ${modules[*]} may be linked into an app extension"
  return "$red"
}

case "${1:-}" in
  flags) shift; flags "$@" ;;
  extensions) shift; extensions "$@" ;;
  *) usage ;;
esac
