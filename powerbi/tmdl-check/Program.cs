// Load the Power BI semantic model's TMDL with Microsoft's Tabular Object
// Model and check it the way Power BI Desktop would on open, without
// Desktop:
//   * the TMDL deserializes (syntax, object types, property names);
//   * every Table[Column], 'Table'[Column] and [Measure] reference in DAX
//     resolves;
//   * relationships join columns of the same data type, from many to one;
//   * every import partition reads a mart CSV that exists and has the
//     table's columns;
//   * the model survives a serialize/deserialize round trip unchanged.
//
// Usage: dotnet run -- <SemanticModel folder> <marts folder> <json out>
using System.Text.RegularExpressions;
using Microsoft.AnalysisServices.Tabular;

var modelDir = Path.GetFullPath(args.Length > 0 ? args[0] : "../CanadaImmunization.SemanticModel");
var martsDir = Path.GetFullPath(args.Length > 1 ? args[1] : "../../data/marts");
var jsonOut = args.Length > 2 ? args[2] : null;
var definition = Path.Combine(modelDir, "definition");

var errors = new List<string>();
Database db = TmdlSerializer.DeserializeDatabaseFromFolder(definition);
Model model = db.Model;
Console.WriteLine($"Deserialized '{db.Name}' (compatibility level {db.CompatibilityLevel}) from {definition}");

var measures = model.Tables.SelectMany(t => t.Measures).ToDictionary(m => m.Name, m => m);
var tables = model.Tables.ToDictionary(t => t.Name, t => t);

// DAX references -----------------------------------------------------------
var qualified = new Regex(@"(?:'(?<t>[^']+)'|(?<t>[A-Za-z_][A-Za-z0-9_]*))\[(?<c>[^\]]+)\]");
var bare = new Regex(@"(?<![A-Za-z0-9_'\]])\[(?<m>[^\]]+)\]");
int refs = 0;
foreach (var m in measures.Values)
{
    var expr = m.Expression;
    foreach (Match x in qualified.Matches(expr))
    {
        refs++;
        var t = x.Groups["t"].Value; var c = x.Groups["c"].Value;
        if (!tables.TryGetValue(t, out var tab))
            errors.Add($"measure [{m.Name}]: unknown table {t}");
        else if (tab.Columns.Find(c) is null && tab.Measures.Find(c) is null)
            errors.Add($"measure [{m.Name}]: {t}[{c}] does not exist");
    }
    foreach (Match x in bare.Matches(qualified.Replace(expr, "")))
    {
        refs++;
        if (!measures.ContainsKey(x.Groups["m"].Value))
            errors.Add($"measure [{m.Name}]: unknown measure [{x.Groups["m"].Value}]");
    }
}

// Relationships --------------------------------------------------------------
foreach (var r in model.Relationships.OfType<SingleColumnRelationship>())
{
    if (r.FromColumn.DataType != r.ToColumn.DataType)
        errors.Add($"relationship {r.Name}: {r.FromColumn.DataType} -> {r.ToColumn.DataType}");
    if (r.FromCardinality != RelationshipEndCardinality.Many || r.ToCardinality != RelationshipEndCardinality.One)
        errors.Add($"relationship {r.Name}: expected many-to-one");
}

// Partitions against the mart CSVs --------------------------------------------
var csvName = new Regex("\"(?<f>[a-z_]+\\.csv)\"");
foreach (var t in model.Tables)
{
    foreach (var p in t.Partitions)
    {
        if (p.Source is not MPartitionSource ms) { errors.Add($"{t.Name}: partition is not Power Query"); continue; }
        var f = csvName.Match(ms.Expression);
        if (!f.Success) { errors.Add($"{t.Name}: no CSV file in partition"); continue; }
        var path = Path.Combine(martsDir, f.Groups["f"].Value);
        if (!File.Exists(path)) { errors.Add($"{t.Name}: {path} not found"); continue; }
        var header = File.ReadLines(path).First().Split(',');
        foreach (var c in t.Columns.OfType<DataColumn>())
            if (!header.Contains(c.SourceColumn))
                errors.Add($"{t.Name}.{c.Name}: column {c.SourceColumn} not in {f.Groups["f"].Value}");
    }
}

// Round trip -------------------------------------------------------------------
var tmp = Path.Combine(Path.GetTempPath(), "tmdl-roundtrip-" + Guid.NewGuid().ToString("N"));
TmdlSerializer.SerializeDatabaseToFolder(db, tmp);
var db2 = TmdlSerializer.DeserializeDatabaseFromFolder(tmp);
foreach (var m in measures.Values)
{
    var m2 = db2.Model.Tables[m.Table.Name].Measures.Find(m.Name);
    if (m2 is null || m2.Expression.Trim() != m.Expression.Trim())
        errors.Add($"round trip changed measure [{m.Name}]");
}
if (db2.Model.Relationships.Count != model.Relationships.Count) errors.Add("round trip changed relationships");
Directory.Delete(tmp, recursive: true);

var summary = new
{
    database = db.Name,
    compatibility_level = db.CompatibilityLevel,
    tables = model.Tables.Select(t => new
    {
        name = t.Name,
        columns = t.Columns.OfType<DataColumn>().Count(),
        measures = t.Measures.Select(m => m.Name).ToArray(),
    }).ToArray(),
    relationships = model.Relationships.Count,
    measure_count = measures.Count,
    dax_references_checked = refs,
    errors,
    passed = errors.Count == 0,
};
var json = System.Text.Json.JsonSerializer.Serialize(summary, new System.Text.Json.JsonSerializerOptions { WriteIndented = true });
Console.WriteLine(json);
if (jsonOut is not null) { Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(jsonOut))!); File.WriteAllText(jsonOut, json); }
return errors.Count == 0 ? 0 : 1;
