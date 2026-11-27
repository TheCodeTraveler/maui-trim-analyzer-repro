#!/usr/bin/env bash
# Builds each leg, writes results/<leg>.log and results/results.json, exits 0 only if every leg matches its expectation.
set -u
cd "$(dirname "$0")"
mkdir -p results
fail=0
rows=()

run_leg() { # name project expectation(bug|clean) extra-args...
  local name=$1 project=$2 expect=$3; shift 3
  local log=results/$name.log
  dotnet restore "$project" > results/$name.restore.log 2>&1 || { echo "restore failed for $name"; fail=1; return; }
  local props
  props=$(dotnet msbuild "$project" -getProperty:EnableTrimAnalyzer,SuppressTrimAnalysisWarnings,EnableAotAnalyzer -p:Configuration=Release "$@" 2>&1 | tr -d '\n ')
  dotnet build "$project" -c Release --no-restore --no-incremental -p:TreatWarningsAsErrors=false "$@" > "$log" 2>&1
  local rc=$?
  local il2026=0 il2057=0 il3050=0
  grep -q 'warning IL2026' "$log" && il2026=1
  grep -q 'warning IL2057' "$log" && il2057=1
  grep -q 'warning IL3050' "$log" && il3050=1
  local ok=0
  if [ $rc -eq 0 ] && [ $il3050 -eq 1 ]; then # IL3050 proves the build analyzed Probe.cs at all
    if [ "$expect" = bug ] && [ $il2026 -eq 0 ] && [ $il2057 -eq 0 ]; then ok=1; fi
    if [ "$expect" = clean ] && [ $il2026 -eq 1 ] && [ $il2057 -eq 1 ]; then ok=1; fi
  fi
  [ $ok -eq 1 ] || fail=1
  local want="IL2026,IL2057 reported"; [ "$expect" = bug ] && want="IL2026,IL2057 MISSING (only IL3050)"
  echo "RESULT leg=$name expected=[$want] observed=[IL2026=$il2026 IL2057=$il2057 IL3050=$il3050 build_rc=$rc] props=$props pass=$ok"
  rows+=("$name|$want|IL2026=$il2026 IL2057=$il2057 IL3050=$il3050 rc=$rc|$props|$ok")
}

run_leg bug-maui-library MauiLib/MauiLib.csproj bug
run_leg control-plain-library PlainLib/PlainLib.csproj clean
run_leg fix-opt-out MauiLib/MauiLib.csproj clean -p:_MauiDoNotConfigureTrimAnalyzer=true

{
  echo '| Leg | Expected | Observed | Properties | Pass |'
  echo '|---|---|---|---|---|'
  for r in "${rows[@]}"; do IFS='|' read -r a b c d e <<<"$r"; echo "| $a | $b | $c | \`$d\` | $([ "$e" = 1 ] && echo yes || echo NO) |"; done
} > results/summary.md
cat results/summary.md
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat results/summary.md >> "$GITHUB_STEP_SUMMARY"
[ ${#rows[@]} -eq 3 ] || fail=1
if [ $fail -eq 0 ]; then echo "REPRO-OK: bug shown, control and fix clean"; else echo "REPRO-FAILED"; fi
exit $fail
