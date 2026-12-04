#!/usr/bin/env bash
set -u
cd "$(dirname "$0")" || exit 1
rm -rf results .fixleg .workaround-dbt
mkdir -p results
fail=0
rows=()

BUG_PROPS="EnableTrimAnalyzer=false SuppressTrimAnalysisWarnings=true EnableAotAnalyzer=true"
CLEAN_PROPS="EnableTrimAnalyzer=true EnableAotAnalyzer=true"

# A failing msbuild call must fail the leg, not read as an empty value.
get_property() {
  local project=$1 property=$2; shift 2
  dotnet msbuild "$project" -getProperty:"$property" -p:Configuration=Release "$@" 2>/dev/null
}

run_leg() {
  local name=$1 project=$2 expect=$3 expected_props=$4; shift 4
  local log=results/$name.log
  dotnet restore "$project" "$@" > "results/$name.restore.log" 2>&1 || { echo "RESULT leg=$name restore failed"; fail=1; rows+=("$name|restore failed|-|-|0"); return; }

  local props_ok=1 props_seen="" pair prop want got
  for pair in $expected_props; do
    prop=${pair%%=*}; want=${pair#*=}
    got=$(get_property "$project" "$prop" "$@") || { props_ok=0; got="<msbuild failed>"; }
    props_seen="${props_seen:+$props_seen }$prop=$got"
    [ "$got" = "$want" ] || props_ok=0
  done

  dotnet build "$project" -c Release --no-restore --no-incremental --disable-build-servers "$@" > "$log" 2>&1
  local rc=$?
  local il2026=0 il2057=0 il3050=0
  grep -q 'warning IL2026' "$log" && il2026=1
  grep -q 'warning IL2057' "$log" && il2057=1
  grep -q 'warning IL3050' "$log" && il3050=1

  local ok=0
  if [ $rc -eq 0 ] && [ $props_ok -eq 1 ] && [ $il3050 -eq 1 ]; then # IL3050 proves the build analyzed Probe.cs at all
    if [ "$expect" = bug ] && [ $il2026 -eq 0 ] && [ $il2057 -eq 0 ]; then ok=1; fi
    if [ "$expect" = clean ] && [ $il2026 -eq 1 ] && [ $il2057 -eq 1 ]; then ok=1; fi
  fi
  [ $ok -eq 1 ] || fail=1
  local want_text="IL2026,IL2057,IL3050 reported"; [ "$expect" = bug ] && want_text="IL2026,IL2057 MISSING (only IL3050)"
  echo "RESULT leg=$name expected=[$want_text; $expected_props] observed=[IL2026=$il2026 IL2057=$il2057 IL3050=$il3050 build_rc=$rc;$props_seen] pass=$ok"
  rows+=("$name|$want_text|IL2026=$il2026 IL2057=$il2057 IL3050=$il3050 rc=$rc|$props_seen|$ok")
}

run_leg bug-maui-library MauiLib/MauiLib.csproj bug "$BUG_PROPS"
run_leg bug-explicit-only-library ExplicitOnlyLib/ExplicitOnlyLib.csproj bug "$BUG_PROPS"
run_leg bug-aot-only-library AotOnlyLib/AotOnlyLib.csproj bug "$BUG_PROPS"
run_leg bug-trimmable-only-library TrimmableOnlyLib/TrimmableOnlyLib.csproj bug "$BUG_PROPS"
run_leg control-plain-library PlainLib/PlainLib.csproj clean "$CLEAN_PROPS"
run_leg control-plain-aot-only-library PlainAotOnlyLib/PlainAotOnlyLib.csproj clean "$CLEAN_PROPS"
run_leg control-plain-explicit-only-library PlainExplicitOnlyLib/PlainExplicitOnlyLib.csproj clean "$CLEAN_PROPS"
run_leg control-plain-trimmable-only-library PlainTrimmableOnlyLib/PlainTrimmableOnlyLib.csproj clean "$CLEAN_PROPS"
run_leg workaround-opt-out MauiLib/MauiLib.csproj clean "$CLEAN_PROPS" -p:_MauiDoNotConfigureTrimAnalyzer=true

# Directory.Build.targets is imported after the package's nuget.g.targets, so it wins with only public properties.
mkdir -p .workaround-dbt
cp -R MauiLib shared .workaround-dbt/
rm -rf .workaround-dbt/MauiLib/obj .workaround-dbt/MauiLib/bin
cat > .workaround-dbt/Directory.Build.targets <<'XML'
<Project>
  <PropertyGroup>
    <EnableTrimAnalyzer>true</EnableTrimAnalyzer>
  </PropertyGroup>
</Project>
XML
run_leg workaround-directory-build-targets .workaround-dbt/MauiLib/MauiLib.csproj clean "$CLEAN_PROPS"

# Fix legs: a private package folder holds a patched copy of the shipped targets; build servers are off
# because a warm server keeps the old import and reports a false "still broken".
mkdir -p .fixleg
cp -R MauiLib ExplicitOnlyLib AotOnlyLib TrimmableOnlyLib shared .fixleg/
rm -rf .fixleg/MauiLib/obj .fixleg/MauiLib/bin .fixleg/ExplicitOnlyLib/obj .fixleg/ExplicitOnlyLib/bin .fixleg/AotOnlyLib/obj .fixleg/AotOnlyLib/bin .fixleg/TrimmableOnlyLib/obj .fixleg/TrimmableOnlyLib/bin
export NUGET_PACKAGES="$PWD/.fixleg/packages"
dotnet restore .fixleg/MauiLib/MauiLib.csproj > results/fix-patch-restore.log 2>&1 || { echo "fix leg restore failed"; fail=1; }
targets=$(find "$NUGET_PACKAGES/microsoft.maui.controls.build.tasks/11.0.10/buildTransitive/netstandard2.0" -name Microsoft.Maui.Controls.Common.targets 2>/dev/null | head -n 1)
patched=0
if [ -n "$targets" ]; then
  perl -pi -e 's/(\x27\$\(TrimMode\)\x27 != \x27full\x27) (">)/$1 and \x27\$(IsTrimmable)\x27 != \x27true\x27 and \x27\$(IsAotCompatible)\x27 != \x27true\x27 $2/; s/<EnableTrimAnalyzer>false/<EnableTrimAnalyzer Condition=" \x27\$(EnableTrimAnalyzer)\x27 == \x27\x27 ">false/' "$targets"
  grep -q "IsTrimmable)' != 'true'" "$targets" && grep -q "IsAotCompatible)' != 'true'" "$targets" && grep -q "EnableTrimAnalyzer Condition" "$targets" && patched=1
fi
if [ $patched -eq 1 ]; then
  run_leg fix-patched-maui-library .fixleg/MauiLib/MauiLib.csproj clean "$CLEAN_PROPS"
  run_leg fix-patched-explicit-only-library .fixleg/ExplicitOnlyLib/ExplicitOnlyLib.csproj clean "$CLEAN_PROPS"
  run_leg fix-patched-aot-only-library .fixleg/AotOnlyLib/AotOnlyLib.csproj clean "$CLEAN_PROPS"
  run_leg fix-patched-trimmable-only-library .fixleg/TrimmableOnlyLib/TrimmableOnlyLib.csproj clean "$CLEAN_PROPS"
else
  echo "RESULT leg=fix-patch failed: patch text absent from ${targets:-<targets file not found>}"
  fail=1
fi
unset NUGET_PACKAGES

expect_row() {
  local r
  for r in "${rows[@]}"; do IFS='|' read -r a _ _ _ e <<<"$r"; [ "$a" = "$1" ] && { [ "$e" = 1 ] && echo yes || echo NO; return; }; done
  echo NO
}
all_yes() { local n; for n in "$@"; do [ "$(expect_row "$n")" = yes ] || { echo NO; return; }; done; echo yes; }
bug=$(all_yes bug-maui-library bug-explicit-only-library bug-aot-only-library bug-trimmable-only-library)
control=$(all_yes control-plain-library control-plain-aot-only-library control-plain-explicit-only-library control-plain-trimmable-only-library)
workaround=$(all_yes workaround-opt-out workaround-directory-build-targets)
fix=$(all_yes fix-patched-maui-library fix-patched-explicit-only-library fix-patched-aot-only-library fix-patched-trimmable-only-library)
sdk=$(dotnet --version)
controls=$(grep -o '"Microsoft.Maui.Controls/[^"]*"' MauiLib/obj/project.assets.json 2>/dev/null | head -n 1 | tr -d '"')

{
  echo "Bug reproduced: $bug. Control clean: $control. Workarounds clean: $workaround. Patched fix clean: $fix."
  echo
  echo "SDK: $sdk. Resolved package: ${controls:-unknown}."
  echo
  echo '| Leg | Expected | Observed | Properties | Pass |'
  echo '|---|---|---|---|---|'
  for r in "${rows[@]}"; do IFS='|' read -r a b c d e <<<"$r"; echo "| $a | $b | $c | \`$d\` | $([ "$e" = 1 ] && echo yes || echo NO) |"; done
} > results/summary.md
cat results/summary.md
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat results/summary.md >> "$GITHUB_STEP_SUMMARY"
[ ${#rows[@]} -eq 14 ] || fail=1
if [ $fail -eq 0 ]; then echo "REPRO-OK: bug shown, control, workarounds and patched fix clean"; else echo "REPRO-FAILED"; fi
exit $fail
