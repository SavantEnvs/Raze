#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Known-answer tests for Raze's FileSys container layer: mayhem/out/fs_list (built by build.sh with
# normal flags) opens each container in mayhem/testdata and prints "<name> <size> <fnv1a32>" per entry;
# every line must match mayhem/testdata/expected.txt, which was generated independently (Python's
# zipfile/struct writers + an FNV-1a of the original payloads). This covers zip stored/deflate/
# lzma entries, a Build GRP and a PWAD. (No bzip2 zip: upstream DecompressorBZ2::Read returns
# "len - avail_out" after len was already consumed, i.e. 0, so bzip2 entries read back empty.)
TOOL="$SRC/mayhem/out/fs_list"
[ -x "$TOOL" ] || { echo "missing $TOOL (build.sh must build it)" >&2; emit_ctrf "raze-fs-kat" 0 1; exit 1; }
passed=0; failed=0
for c in $(cut -d' ' -f1 mayhem/testdata/expected.txt | sort -u); do
  want=$(awk -v c="$c" '$1==c {print $2" "$3" "$4}' mayhem/testdata/expected.txt | tr 'A-Z' 'a-z' | sort)
  got=$("$TOOL" "mayhem/testdata/$c" 2>&1 | tr 'A-Z' 'a-z' | sort)
  if [ -n "$want" ] && [ "$want" = "$got" ]; then
    passed=$((passed+1)); echo "PASS $c"
  else
    failed=$((failed+1)); echo "FAIL $c"; diff <(echo "$want") <(echo "$got") || true
  fi
done
emit_ctrf "raze-fs-kat" "$passed" "$failed" 0
