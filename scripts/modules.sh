# cl_kit's modules, built from source as static libraries in their layers. Sourced (bash) by scripts/build.sh,
# Checks/run.sh and by each app that vendors cl_kit (its own build and checks source the vendored copy's file). The same
# folders are SwiftPM targets of the same names (Package.swift): this file stays while the apps move over to it.
#
#   ProfileCore   Core/*.swift       Foundation only (Combine where there is one); imports nothing of ours. For app extensions
#                                    too (a widget links it)
#   SafeFS        SafeFS/*.swift     Foundation only; files without links or half-written ones, sizes, watches. For app extensions
#                                    too; imports nothing of ours
#   Runs          Run/*.swift        Foundation only; the one runner, a program kept running, the cleaned environment, the process
#                                    table; imports nothing of ours
#   ClaudeAuth    Auth/*.swift       imports ProfileCore and Runs: one folder's Claude Code sign-in, ClaudeSignIn, a switch's state.
#                                    It never reads the Keychain and never holds a token
#   ClaudeHooks   Hooks/*.swift      imports ClaudeAuth, Runs and SafeFS: Claude Code's settings file, Waiting on you and its ask
#   SafeNet       Net/*.swift        Foundation, os, Darwin: https requests that keep nothing, capped, with no redirect elsewhere; the
#                                    process's shared URL cache off. Imports nothing of ours; holds no token
#   AppLifecycle  Lifecycle/*.swift  imports SafeFS and SafeNet: the trash watch, the writers' gate, data removal, the update check,
#                                    the doctor
#
# and one on its own, apart from the layers (it imports nothing of ours, and no layer imports it):
#
#   AddressPrivacy  Privacy/*.swift  Foundation, AppKit, CoreImage, Combine, SwiftUI: an account address hidden on screen. For app
#                                    extensions too
#
# and on top of AddressPrivacy (it imports that one only; nothing of ours imports it):
#
#   MenuRows     MenuRows/*.swift   Foundation, AppKit: one account row of a menu
#
# and the two that call agent-usage's C library, compiled against copies of its headers (CAgentUsageV2/, CAgentUsageDirect/); an app's
# own link gives them the library:
#
#   AgentUsageExchange  Exchange/*.swift  imports ProfileCore, SafeFS and AppLifecycle, never ClaudeAuth: the readings this user's programs
#                                    share. With the library's minimal variant, or the consumer one
#   AgentUsageDirect    Direct/*.swift    imports AgentUsageExchange, what it imports, and ClaudeAuth: reading with the app's own
#                                    credential. With the consumer variant only
#
#   kit_build OUT [swiftc flags...]                        builds the seven layers into OUT (-O, -Onone, -enable-testing are the caller's)
#   kit_link OUT                                           prints the flags that link them, one per line
#   kit_build_net OUT [swiftc flags...]                    builds SafeNet on its own into OUT (it needs none of the others there)
#   kit_net_link OUT                                       prints the flags that link it on its own, one per line
#   kit_build_privacy OUT [swiftc flags...]                builds AddressPrivacy into OUT
#   kit_privacy_link OUT                                   prints the flags that link it (with its frameworks), one per line
#   kit_build_menurows OUT [swiftc flags...]               builds MenuRows into OUT, which must already hold AddressPrivacy
#                                                          (kit_build_privacy into the same OUT)
#   kit_menurows_link OUT                                  prints the flags that link it, one per line: put them BEFORE
#                                                          kit_privacy_link's (a static library comes before the ones it
#                                                          needs)
#   kit_build_exchange OUT [swiftc flags...]               builds AgentUsageExchange into OUT, which must already hold the seven layers
#   kit_exchange_link OUT LIBRARY                          prints the flags that link it with agent-usage's LIBRARY (the .a file), one per
#                                                          line: put them BEFORE kit_link's
#   kit_build_direct OUT [swiftc flags...]                 builds AgentUsageDirect into OUT, which must already hold AgentUsageExchange
#   kit_direct_link OUT LIBRARY                            prints the flags that link both with the consumer LIBRARY, one per line: put them
#                                                          BEFORE kit_link's
#   kit_sources Core|SafeFS|Run|Auth|Hooks|Lifecycle|Net|Privacy|MenuRows|Exchange|Direct [left-out names...]  prints a module's source files, one per line
#
# Every module: Swift 6 language mode, macOS 13, arm64. Needs $kit_root only if this file isn't in <kit>/scripts/.

kit_root="${kit_root:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
kit_target="arm64-apple-macos13.0"

kit_sources() {
  local dir="$1"; shift
  local f b s out
  for f in "$kit_root/$dir"/*.swift; do
    [ -e "$f" ] || continue
    b="$(basename "$f")"
    out=0; for s in "$@"; do [ "$s" = "$b" ] && out=1; done
    [ "$out" = 1 ] || printf '%s\n' "$f"
  done
}

# kit_module NAME FOLDER OUT [swiftc flags...]: one module and its static library into OUT, which holds the ones it imports
kit_module() {
  local name="$1" dir="$2" out="$3"; shift 3
  local srcs=() f
  while IFS= read -r f; do srcs+=("$f"); done < <(kit_sources "$dir")
  [ "${#srcs[@]}" -gt 0 ] || { echo "kit_module: no sources in $kit_root/$dir" >&2; return 1; }
  mkdir -p "$out"
  rm -f "$out/lib$name.a"
  swiftc -swift-version 6 -parse-as-library -target "$kit_target" "$@" -module-name "$name" -I "$out" \
    -emit-module -emit-module-path "$out/$name.swiftmodule" -emit-library -static -o "$out/lib$name.a" "${srcs[@]}"
}

kit_build() {
  local out="$1"; shift
  case "${1:-}" in keychain|no-keychain) echo "kit_build: the keychain word is gone (26.11.10): kit_build OUT [swiftc flags...]" >&2; return 64 ;; esac
  kit_module ProfileCore Core "$out" "$@" -application-extension || return 1
  kit_module SafeFS SafeFS "$out" "$@" -application-extension || return 1
  kit_module Runs Run "$out" "$@" || return 1
  kit_module ClaudeAuth Auth "$out" "$@" || return 1
  kit_module ClaudeHooks Hooks "$out" "$@" || return 1
  kit_module SafeNet Net "$out" "$@" || return 1
  kit_module AppLifecycle Lifecycle "$out" "$@" || return 1
}

kit_link() { printf '%s\n' -I "$1" -L "$1" -lAppLifecycle -lSafeNet -lClaudeHooks -lClaudeAuth -lRuns -lSafeFS -lProfileCore; }

kit_build_net() { local out="$1"; shift; kit_module SafeNet Net "$out" "$@"; }

kit_net_link() { printf '%s\n' -I "$1" -L "$1" -lSafeNet; }

kit_build_privacy() { local out="$1"; shift; kit_module AddressPrivacy Privacy "$out" "$@" -application-extension; }

kit_privacy_link() {
  printf '%s\n' -I "$1" -L "$1" -lAddressPrivacy -framework AppKit -framework SwiftUI -framework CoreImage -framework Combine
}

kit_build_menurows() {
  local out="$1"; shift
  [ -f "$out/AddressPrivacy.swiftmodule" ] || [ -d "$out/AddressPrivacy.swiftmodule" ] || { echo "kit_build_menurows: no AddressPrivacy in $out (kit_build_privacy first)" >&2; return 1; }
  kit_module MenuRows MenuRows "$out" "$@"
}

kit_menurows_link() { printf '%s\n' -I "$1" -L "$1" -lMenuRows; }

# (one copy of the headers beside the modules: whoever imports a module finds what it was compiled against)
kit_headers() { rm -rf "$2/$1"; mkdir -p "$2/$1"; cp "$kit_root/$1"/*.h "$kit_root/$1/module.modulemap" "$2/$1/"; }

kit_build_exchange() {
  local out="$1"; shift
  [ -f "$out/libAppLifecycle.a" ] || { echo "kit_build_exchange: no layers in $out (kit_build first)" >&2; return 1; }
  kit_headers CAgentUsageV2 "$out"
  kit_module AgentUsageExchange Exchange "$out" "$@" -package-name cl_kit
}

kit_exchange_link() { printf '%s\n' -I "$1" -L "$1" -lAgentUsageExchange "$2"; }

kit_build_direct() {
  local out="$1"; shift
  [ -f "$out/libAgentUsageExchange.a" ] || { echo "kit_build_direct: no AgentUsageExchange in $out (kit_build_exchange first)" >&2; return 1; }
  kit_headers CAgentUsageDirect "$out"
  kit_module AgentUsageDirect Direct "$out" "$@" -package-name cl_kit
}

kit_direct_link() { printf '%s\n' -I "$1" -L "$1" -lAgentUsageDirect -lAgentUsageExchange "$2"; }
