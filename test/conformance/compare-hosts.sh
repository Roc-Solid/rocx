#!/usr/bin/env bash
# The examples linked with two server hosts, the same app objects: another tree's libhost.a (one from
# before D-158: signals.rs) and this tree's (the engine's server mode); then
# test/conformance/compare-server.mjs compares every page reached by links, byte for byte.
#
#   test/conformance/compare-hosts.sh <other tree> <out dir>      # builds <out>/<app>-{master,engine}
#   APPS="tasks journal" test/conformance/compare-hosts.sh …
#   node test/conformance/compare-server.mjs --a <out>/tasks-master --b <out>/tasks-engine --seed / \
#     --port 8752 -- --static <a deploy build's static/>
#
# The other tree's server/platform glue must match this one's but for comments (it does for master
# just before D-158). This tree's libhost.a is put back after, also on failure.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
other="$1"
out="$2"
cd "$repo"
roc="$repo/.tools/roc-active"
mkdir -p "$out"
lib=server/platform/targets/arm64mac/libhost.a
apps="${APPS:-hello tasks journal board}"
build() { "$roc" build --target=arm64mac --opt=speed --specialize=no --output="$out/$1-$2" "examples/$1/main.roc" >/dev/null 2>"$out/$1-$2.log" || [ $? -eq 2 ]; }
for app in $apps; do bin/rocx generate "examples/$app" >/dev/null; build "$app" engine; done
cp "$lib" "$out/libhost-engine.a"
trap 'cp "$out/libhost-engine.a" "$repo/$lib"' EXIT
cp "$other/$lib" "$lib"
for app in $apps; do build "$app" master; done
