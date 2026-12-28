using Accounting.DataLayer;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Accounting.Tests;

public sealed class ReportMappingIdDataOverrideTests
{
    private const string MigrationId = "20261228_001_report_mapping_iddata_override";

    [Fact]
    public void Manifest_RegistersMigrationLastWithExistingFiles()
    {
        string directory = FindMigratorDirectory();
        using JsonDocument manifest = JsonDocument.Parse(File.ReadAllText(Path.Combine(directory, "migrations.manifest.json")));
        JsonElement[] migrations = manifest.RootElement.GetProperty("migrations").EnumerateArray().ToArray();
        JsonElement migration = migrations.Single(entry => entry.GetProperty("id").GetString() == MigrationId);

        // Must run after every migration that recreates a report package.
        Assert.All(
            migrations.Where(entry => string.CompareOrdinal(entry.GetProperty("id").GetString(), MigrationId) < 0),
            entry => Assert.True(entry.GetProperty("order").GetInt32() < migration.GetProperty("order").GetInt32()));
        foreach (string name in new[] { "script", "rollbackScript", "checkScript" })
        {
            Assert.True(File.Exists(Path.Combine(directory, migration.GetProperty(name).GetString()!)), name);
        }
    }

    [Fact]
    public void Migration_PatchesEveryPackageThatReadsMappings()
    {
        string sql = ReadMigration("V20261228_001__report_mapping_iddata_override.sql");

        foreach (string package in new[]
                 {
                     "ACCT_REPORT_ENGINE_V1", "ACCT_LAPORAN_V2", "ACCT_JURNAL_CLOSING_V2", "ACCT_REPORT_DRILLDOWN_V1"
                 })
        {
            Assert.Contains($"patch_body('{package}')", sql);
        }
    }

    [Fact]
    public void ClientAndPackages_UseTheSameOverrideRule()
    {
        string clientRule = Normalize(ReportSettingRepository.EffectiveScope).Replace(":iddata", "p_IDDATA");
        string packageSql = Normalize(ReadMigration("V20261228_001__report_mapping_iddata_override.sql"))
            .Replace("/* IDDATA_OVERRIDE */ ", string.Empty);

        Assert.Contains(clientRule, packageSql);
        Assert.Contains(ReportSettingRepository.EffectiveScope, ReportSettingRepository.MappingQuery);
        Assert.Contains(ReportSettingRepository.EffectiveScope, ReportSettingRepository.ValidationQuery);
    }

    [Fact]
    public void SaveOwnMapping_OnlyMatchesRowsOfTheCurrentCompany()
    {
        string sql = Normalize(ReportSettingRepository.SaveOwnMappingSql);

        Assert.Contains("ON (target.IDDATA = :iddata", sql);
        Assert.Contains("VALUES (source.SECTION_ID, :jenisAkunting, :iddata,", sql);
    }

    [Fact]
    public void SettingForm_NeverUpdatesAMappingByIdAlone()
    {
        string form = File.ReadAllText(Path.Combine(FindMigratorDirectory(), "..", "..", "..", "Form", "FrmSettingRL.cs"));
        MatchCollection updates = Regex.Matches(form, @"UPDATE ACCT_REPORT_SECTION_ACCOUNT\b[^;]*;");

        Match update = Assert.Single(updates);
        Assert.Contains("AND IDDATA = :iddata", update.Value);
        Assert.DoesNotContain("IDDATA IS NULL", update.Value);
    }

    private static string ReadMigration(string name) =>
        File.ReadAllText(Path.Combine(FindMigratorDirectory(), "migrations", name));

    private static string Normalize(string value) => Regex.Replace(value, @"\s+", " ").Trim();

    private static string FindMigratorDirectory()
    {
        for (DirectoryInfo? directory = new(AppContext.BaseDirectory); directory != null; directory = directory.Parent)
        {
            string candidate = Path.Combine(directory.FullName, "Accounting", "Utilities", "Sql", "GLMigrator");
            if (File.Exists(Path.Combine(candidate, "migrations.manifest.json")))
            {
                return candidate;
            }
        }

        throw new DirectoryNotFoundException("GLMigrator directory not found.");
    }
}
