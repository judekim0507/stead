#!/bin/bash
# Interactive macOS check. Keep the test window uncovered during each run.
set -eu
cd "$(dirname "$0")/.."
out=$(mktemp -d "${TMPDIR:-/tmp}/blue-host.XXXXXXXX")
echo "Captures and traces in $out"
bin=./target/debug/blue
child=
cleanup() {
    if [[ -n "$child" ]]; then
        kill "$child" 2>/dev/null || true
        wait "$child" 2>/dev/null || true
        child=
    fi
}
trap cleanup EXIT
cargo build --locked
BLUE_HOST_CHECK=1 "$bin" --hosted 2>"$out/lifecycle.log" || {
    cat "$out/lifecycle.log"
    exit 1
}
grep -q 'BLUE_HOST_CHECK passed' "$out/lifecycle.log"

# Check both the final state and intermediate actions. A frozen renderer can
# otherwise look correct after returning to the initial space.
script='wait 900; checkpoint start;
down 115 330; move 115 219 280; up; wait 700; checkpoint drag;
down 110 294 shift; up; wait 650; checkpoint range;
key cmd-w; wait 650; checkpoint closed;
key cmd-shift-t; wait 700; checkpoint restored;
swipe 130 380 -211 0 150 ease; swipe 130 380 -195 0 160 ease;
wait 900; checkpoint chained; key ctrl-1; wait 950; checkpoint end'

run_fixture() {
    local name=$1
    shift
    local log="$out/$name.log"
    BLUE_SCRIPT="$script" BLUE_TRACE=1 BLUE_TRACE_FRAMES=1 "$bin" "$@" 2>"$log" &
    child=$!
    for ((i=0; i<300; i++)); do
        if grep -q '^CHECK end ' "$log"; then break; fi
        if ! kill -0 "$child" 2>/dev/null; then break; fi
        sleep 0.1
    done
    grep '^CHECK ' "$log" > "$out/$name.state"
    cat "$out/$name.state"
    test "$(wc -l < "$out/$name.state")" -eq 7
    grep -q '^CHECK end space=0 .*settled=true' "$log"
    grep -q '^CHECK chained space=2 .*settled=true' "$log"
    grep -q '^CHECK drag .*tabs=\[10, 7,' "$log"
    grep -q '^CHECK range .*extent=Some' "$log"
    grep -q '^CHECK closed .*tabs=\[10, 9,' "$log"
    grep -q '^CHECK restored .*tabs=\[10, 32, 9,' "$log"
    awk '/^FRAME_US / {print $2}' "$log" | sort -n | awk '
        { samples[NR] = $1 }
        END {
            if (!NR) exit 1
            printf "%d animation intervals (ms), p50 %.2f, p95 %.2f, max %.2f\n",
                NR, samples[int((NR+1)/2)]/1000, samples[int(0.95*NR+0.999)]/1000, samples[NR]/1000
        }' > "$out/$name.timing"
    # CPU time is cumulative, in minutes:seconds.hundredths. Sample the
    # foreground process twice, away from launch and the last animation.
    sleep 1
    ps -p "$child" -o time=,rss= >> "$out/$name.timing"
    sleep 2
    ps -p "$child" -o time=,rss= >> "$out/$name.timing"
    cat "$out/$name.timing"
    local wid
    wid=$(swift -e "import CoreGraphics
        for w in CGWindowListCopyWindowInfo(.optionOnScreenOnly,0) as! [[String:Any]]
        where (w[\"kCGWindowOwnerPID\"] as? Int) == $child && (w[\"kCGWindowLayer\"] as? Int) == 0 {
            print(w[\"kCGWindowNumber\"]!); break
        }")
    screencapture -x -o -l "$wid" "$out/$name.png"
    cleanup
}

run_fixture standalone
run_fixture hosted --hosted
diff -u "$out/standalone.state" "$out/hosted.state"
echo 'Lifecycle and sidebar checks passed'
