#!/usr/bin/env bash
# Build cl_kit's modules as static libraries into build/ (or OUT), in their layers (ProfileCore, SafeFS, Runs, ClaudeAuth,
# ClaudeHooks, AppLifecycle), AgentUsageExchange and AgentUsageDirect on them (compiled against agent-usage's headers; its library
# is an app's to link), and SafeNet and AddressPrivacy each on its own, then MenuRows on top of AddressPrivacy; optimised, Swift 6
# language mode, macOS 13 (scripts/modules.sh). `swift build` builds the same modules as a package.
#   scripts/build.sh                  into build/
#   OUT=<dir> scripts/build.sh        somewhere else
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/modules.sh"
for a in "$@"; do
  case "$a" in
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown argument: $a" >&2; exit 64 ;;
  esac
done
out="${OUT:-$kit_root/build}"
echo "cl_kit $(tr -d '[:space:]' < "$kit_root/VERSION"): ProfileCore, SafeFS, Runs, ClaudeAuth, ClaudeHooks, AppLifecycle, AgentUsageExchange, AgentUsageDirect, SafeNet, AddressPrivacy, MenuRows into $out"
kit_build "$out" -O
kit_build_exchange "$out" -O
kit_build_direct "$out" -O
kit_build_net "$out" -O
kit_build_privacy "$out" -O
kit_build_menurows "$out" -O
ls "$out"/lib*.a
