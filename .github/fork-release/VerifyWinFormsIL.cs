// Compare the IL of the corrected type across packaging and ReadyToRun compilation.
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Security.Cryptography;

static (Guid Mvid, SortedDictionary<string,string> Bodies) Inspect(string path)
{
    using var file = File.OpenRead(path);
    using var pe = new PEReader(file);
    var meta = pe.GetMetadataReader();
    var type = meta.TypeDefinitions.Select(meta.GetTypeDefinition).Single(t =>
        meta.GetString(t.Name) == "DataStore" && !t.GetDeclaringType().IsNil
        && meta.GetString(meta.GetTypeDefinition(t.GetDeclaringType()).Name) == "DataObject");
    var methods = new SortedDictionary<string,string>();
    foreach (var handle in type.GetMethods())
    {
        var m = meta.GetMethodDefinition(handle);
        if (m.RelativeVirtualAddress == 0) continue;
        var signature = Convert.ToHexString(meta.GetBlobBytes(m.Signature));
        var body = pe.GetMethodBody(m.RelativeVirtualAddress).GetILBytes()
            ?? throw new InvalidDataException("A DataStore method has no managed IL");
        methods.Add(meta.GetString(m.Name) + "/" + signature, Convert.ToHexString(SHA256.HashData(body)));
    }
    if (!methods.Keys.Any(m => m.StartsWith("SetData/", StringComparison.Ordinal))
        || !methods.Keys.Any(m => m.StartsWith("GetFormats/", StringComparison.Ordinal)))
        throw new InvalidDataException("Could not verify the WinForms clipboard dictionary methods");
    return (meta.GetGuid(meta.GetModuleDefinition().Mvid), methods);
}

var input = Inspect(args[0]);
var runtime = Inspect(args[1]);
if (input.Mvid != runtime.Mvid || !input.Bodies.SequenceEqual(runtime.Bodies))
    throw new InvalidDataException("The shared framework's DataObject.DataStore IL differs from the WinForms input");
Console.WriteLine($"Verified IL for {input.Bodies.Count} DataStore methods: source MVID {input.Mvid}, packaged MVID {runtime.Mvid}");
