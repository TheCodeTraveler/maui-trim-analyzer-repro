# maui-trim-analyzer-repro

Referencing `Microsoft.Maui.Controls` silently turns the trim analyzer off in a library, even when the library sets `IsAotCompatible=true` and an explicit `EnableTrimAnalyzer=true`. The AOT analyzer stays on, so IL3050 is reported while IL2026 and IL2057 are hidden.

CI: (run link added after the first run)
Upstream issue: (to be filed)

## Repro

```
./run.sh
```

Needs the .NET SDK from `global.json` (11.0.100). No workload, device or emulator.

## Observed vs expected

Same `shared/Probe.cs` in every leg (calls a `[RequiresUnreferencedCode]` method, a `[RequiresDynamicCode]` method and `Type.GetType(string)`). Libraries set `IsAotCompatible=true` and `EnableTrimAnalyzer=true`.

| Leg | Project | Expected | Observed on Controls 11.0.10 |
|---|---|---|---|
| bug | `MauiLib` (references Microsoft.Maui.Controls 11.0.10) | IL2026, IL2057, IL3050 | `EnableTrimAnalyzer=false`, `SuppressTrimAnalysisWarnings=true`; only IL3050 |
| control | `PlainLib` (same, no MAUI) | IL2026, IL2057, IL3050 | as expected |
| fix | `MauiLib` + `-p:_MauiDoNotConfigureTrimAnalyzer=true` | IL2026, IL2057, IL3050 | as expected |

## CI

`.github/workflows/repro.yml` runs `run.sh` on ubuntu-latest. It is green only when the bug leg shows the bug (IL3050 present, IL2026 and IL2057 absent) and the control and fix legs are clean (all three present). Every leg must reach IL3050, so a build that never analyzed the probe cannot pass. The job summary has the expected-vs-observed table; logs are uploaded as the `results` artifact.

## Root cause

`Microsoft.Maui.Controls.Common.targets` (buildTransitive, imported after the project body) sets `EnableTrimAnalyzer=false` and `SuppressTrimAnalysisWarnings=true` unconditionally unless `_MauiDoNotConfigureTrimAnalyzer`, `PublishAot` or `TrimMode=full` is set. It ignores `IsAotCompatible`/`IsTrimmable` and overrides an explicit user value. The block is a `FIXME` from the .NET 10 bring-up (dotnet/maui#27103), still present in 11.0.10 and main.

Related: dotnet/maui#27316, #30570, #33624, #36441 and dotnet/macios#21351.

## Recommended fix

Skip the block for libraries that opt in:

```xml
<PropertyGroup Condition=" '$(_MauiDoNotConfigureTrimAnalyzer)' != 'true' and '$(PublishAot)' != 'true' and '$(TrimMode)' != 'full' and '$(IsTrimmable)' != 'true' and '$(IsAotCompatible)' != 'true' ">
```

`IsAotCompatible` is checked directly because the SDK derives `IsTrimmable` from it later in evaluation.

User-code workaround (the fix leg): set `_MauiDoNotConfigureTrimAnalyzer=true`. It is undocumented and underscore-prefixed, so it is not a supported opt-out.

## License

MIT, see `LICENSE`.
