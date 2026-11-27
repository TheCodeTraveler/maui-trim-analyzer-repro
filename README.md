# maui-trim-analyzer-repro

Referencing `Microsoft.Maui.Controls` silently turns the trim analyzer off in a library that opts in with `IsAotCompatible=true`, even with an explicit `EnableTrimAnalyzer=true`. The AOT analyzer stays on, so IL3050 is reported while IL2026 and IL2057 are hidden.

CI: (run link added after the first run)
Upstream issue: (to be filed)

## Repro

```
./run.sh
```

Needs the .NET SDK from `global.json`. No workload, device or emulator.

Versions: .NET SDK 11.0.100 (`rollForward: disable`), Microsoft.Maui.Controls 11.0.10, GitHub runner image ubuntu-24.04. `results/summary.md` starts with a verdict line and prints the resolved SDK and package.

## Observed vs expected

Same `shared/Probe.cs` in every leg (calls a `[RequiresUnreferencedCode]` method, a `[RequiresDynamicCode]` method and `Type.GetType(string)`). Each leg also asserts its evaluated properties.

| Leg | Project | Expected | Observed on Controls 11.0.10 |
|---|---|---|---|
| bug-maui-library | `MauiLib` (Controls 11.0.10, `IsAotCompatible` and explicit `EnableTrimAnalyzer=true`) | IL2026, IL2057, IL3050 | `EnableTrimAnalyzer=false`, `SuppressTrimAnalysisWarnings=true`; only IL3050 |
| bug-explicit-only-library | `ExplicitOnlyLib` (Controls 11.0.10, only explicit `EnableTrimAnalyzer=true` and `EnableAotAnalyzer=true`) | IL2026, IL2057, IL3050 | same; only IL3050 |
| bug-aot-only-library | `AotOnlyLib` (Controls 11.0.10, only `IsAotCompatible=true`; the documented, most common opt-in) | IL2026, IL2057, IL3050 | same; only IL3050 |
| control-plain-library | `PlainLib` (same as MauiLib, no MAUI) | IL2026, IL2057, IL3050 | as expected |
| control-plain-aot-only-library | `PlainAotOnlyLib` (same as AotOnlyLib, no MAUI) | IL2026, IL2057, IL3050 | as expected |
| control-plain-explicit-only-library | `PlainExplicitOnlyLib` (same as ExplicitOnlyLib, no MAUI) | IL2026, IL2057, IL3050 | as expected |
| workaround-opt-out | `MauiLib` + `-p:_MauiDoNotConfigureTrimAnalyzer=true` | IL2026, IL2057, IL3050 | as expected (undocumented property) |
| workaround-directory-build-targets | `MauiLib` + `EnableTrimAnalyzer=true` in `Directory.Build.targets` | IL2026, IL2057, IL3050 | as expected (public properties only) |
| fix-patched-maui-library | `MauiLib` with the recommended fix patched into the package's targets | IL2026, IL2057, IL3050 | as expected |
| fix-patched-explicit-only-library | `ExplicitOnlyLib` with the same patch | IL2026, IL2057, IL3050 | as expected |
| fix-patched-aot-only-library | `AotOnlyLib` with the same patch | IL2026, IL2057, IL3050 | as expected |

## CI

`.github/workflows/repro.yml` runs `run.sh` on ubuntu-24.04. It is green only when the bug legs show the bug (IL3050 present, IL2026 and IL2057 absent, properties as asserted) and every other leg is clean (all three present). Every leg must reach IL3050, so a build that never analyzed the probe cannot pass. The job summary starts with a verdict line and has the expected-vs-observed table; logs are uploaded as the `results` artifact. Fix legs use a private package folder and `--disable-build-servers`, because a warm build server keeps the old import.

Scope: shown on net11.0. The block has no TFM condition, so it applies to every target framework that imports the package; the platform builds are not exercised here.

## Root cause

`Microsoft.Maui.Controls.Common.targets` (buildTransitive, imported through `nuget.g.targets` before `Directory.Build.targets`) sets `EnableTrimAnalyzer=false` and `SuppressTrimAnalysisWarnings=true` unless `_MauiDoNotConfigureTrimAnalyzer`, `PublishAot` or `TrimMode=full` is set. It ignores `IsAotCompatible`/`IsTrimmable` and overrides an explicit value set in the project file or `Directory.Build.props`. The block is a `FIXME` from the .NET 10 bring-up (dotnet/maui#27103), still present in 11.0.10 and main.

Related: dotnet/maui#27316, #30570, #33624, #36441 and dotnet/macios#21351.

## Recommended fix

Skip the block for libraries that opt in, and do not override an explicit `EnableTrimAnalyzer`:

```xml
<PropertyGroup Condition=" '$(_MauiDoNotConfigureTrimAnalyzer)' != 'true' and '$(PublishAot)' != 'true' and '$(TrimMode)' != 'full' and '$(IsTrimmable)' != 'true' and '$(IsAotCompatible)' != 'true' ">
  <EnableTrimAnalyzer Condition=" '$(EnableTrimAnalyzer)' == '' ">false</EnableTrimAnalyzer>
  <SuppressTrimAnalysisWarnings>true</SuppressTrimAnalysisWarnings>
</PropertyGroup>
```

`IsAotCompatible` is checked directly because the SDK derives `IsTrimmable` from it later in evaluation. The three fix legs apply this patch to the restored package and pass.

## Workarounds

- Public properties only: set `<EnableTrimAnalyzer>true</EnableTrimAnalyzer>` in `Directory.Build.targets` (imported after the package's block). Leg `workaround-directory-build-targets`.
- Undocumented: `_MauiDoNotConfigureTrimAnalyzer=true`. Leg `workaround-opt-out`.

## License

MIT, see `LICENSE`.
