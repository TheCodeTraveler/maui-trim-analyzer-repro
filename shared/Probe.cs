using System;
using System.Diagnostics.CodeAnalysis;

namespace TrimProbe;

public static class Probe
{
	[RequiresUnreferencedCode("probe")]
	static void NeedsUnreferencedCode() { }

	[RequiresDynamicCode("probe")]
	static void NeedsDynamicCode() { }

	public static void Run()
	{
		NeedsUnreferencedCode();
		NeedsDynamicCode();
	}

	public static Type? Load(string name) => Type.GetType(name);
}
