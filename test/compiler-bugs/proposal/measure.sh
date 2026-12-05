#!/usr/bin/env bash
# The compiler's time and peak memory for the browser's wasm of a made-up app of N pages
# (gen-app.py), built specialized (--specialize=yes, what `rocx build` ships) and boxy
# (--specialize=no). PROPOSAL.md, beside this folder, has what it showed.
#
#   ./measure.sh [N…]     10 and 50 pages by default (a minute and a half). 50 pages specialized
#                         already takes 7.5 GB; 200 took about eight minutes, and 500 did not fit
#                         in 32 GB.
#
# Needs bin/rocx and the browser's host (`just web-host` makes both). ROC picks the compiler
# (.tools/roc-active by default). Each app is written to build/gen<N> here, and stays.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
ROC=${ROC:-$root/.tools/roc-active}
sizes=("$@")
[ ${#sizes[@]} -eq 0 ] && sizes=(10 50)
# Peak memory: BSD's time says it in bytes (-l), GNU's in KiB (-v).
if /usr/bin/time -l true >/dev/null 2>&1; then flag=-l; unit=1048576; else flag=-v; unit=1024; fi
printf '%-6s %-12s %8s %10s %12s\n' pages build seconds 'peak MiB' 'wasm bytes'
for n in "${sizes[@]}"; do
	app=$here/build/gen$n
	rm -rf "$app"
	python3 "$here/gen-app.py" "$n" "$app" >/dev/null
	"$root/bin/rocx" generate "$app" --client "$app/build/client" >/dev/null 2>&1
	for mode in yes no; do
		out=$app/build/specialize-$mode.wasm
		started=$SECONDS
		if /usr/bin/time $flag "$ROC" build --target=wasm32 --opt=size --specialize=$mode --output="$out" "$app/build/client/main.roc" >"$app/build/specialize-$mode.log" 2>&1; then
			peak=$(awk -v unit="$unit" 'tolower($0) ~ /maximum resident set size/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) printf "%d", $i / unit }' "$app/build/specialize-$mode.log")
			printf '%-6s %-12s %8s %10s %12s\n' "$n" "$([ $mode = yes ] && echo specialized || echo boxy)" "$((SECONDS - started))" "$peak" "$(wc -c < "$out" | tr -d ' ')"
		else
			printf '%-6s %-12s %8s   failed: see %s\n' "$n" "$([ $mode = yes ] && echo specialized || echo boxy)" "$((SECONDS - started))" "${app#"$root"/}/build/specialize-$mode.log"
		fi
	done
done
