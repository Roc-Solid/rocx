#!/usr/bin/env bash
# Builds each app, specialized (--specialize=yes) and not, on platform/main.roc: a platform whose
# app gives it a Model it passes from `init` to `read` unboxed, built as an archive (no host is
# needed). Each app reads the polymorphic constant `empty` into its Model. Every build should
# succeed. A DEBUG compiler stops the specialized build of app.roc, app_direct.roc and app_value.roc
# in post-check monotype ("postcheck invariant violated: a read of polymorphic constant root N names
# no instance (edge use)"); app_helper.roc, whose `init` is a top-level function, builds. A release
# compiler doesn't check the invariant and builds them all without a word, past a state its own
# checks call impossible. So this shows only with a debug build of the compiler:
#
#     ROC=…/roc-fork/zig-out/bin/roc ./repro.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cd "$here"
"$roc" version
for app in app app_direct app_value app_helper; do
	for specialize in yes no; do
		said=$("$roc" build --no-cache --specialize="$specialize" --output="$out/$app-$specialize.a" "$app.roc" 2>&1)
		code=$?
		printf '%-15s --specialize=%-3s exit %-3s %s\n' "$app.roc" "$specialize" "$code" "$(grep -oE 'invariant violated: [^(]*|Segmentation fault|[0-9]+ errors and [0-9]+ warnings' <<< "$said" | head -1)"
	done
done
