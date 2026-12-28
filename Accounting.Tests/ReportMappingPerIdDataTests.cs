using Accounting.DataLayer;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Accounting.Tests;

public sealed class ReportMappingPerIdDataTests
{
    private const string MigrationId = "20261228_001_report_mapping_per_iddata";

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
        string sql = ReadMigration("V20261228_001__report_mapping_per_iddata.sql");

        foreach (string package in new[]
                 {
                     "ACCT_REPORT_ENGINE_V1", "ACCT_LAPORAN_V2", "ACCT_JURNAL_CLOSING_V2", "ACCT_REPORT_DRILLDOWN_V1"
                 })
        {
            Assert.Contains($"patch_body('{package}')", sql);
        }
    }

    [Fact]
    public void ClientAndPackages_UseTheSameOwnSettingsRule()
    {
        string clientRule = Normalize(ReportSettingRepository.EffectiveScope).Replace(":iddata", "p_IDDATA");
        string packageSql = Normalize(ReadMigration("V20261228_001__report_mapping_per_iddata.sql"));

        Assert.Contains(clientRule, packageSql);
        Assert.Contains(ReportSettingRepository.EffectiveScope, ReportSettingRepository.MappingQuery);
        Assert.Contains(ReportSettingRepository.EffectiveScope, ReportSettingRepository.ValidationQuery);
    }

    [Fact]
    public void SaveOwnMapping_OnlyMatchesRowsOfTheCurrentCompany()
    {
        string sql = Normalize(ReportSettingRepository.SaveOwnMappingSql);

        Assert.Contains("ON (target.IDDATA = :iddata", sql);
        Assert.DoesNotContain("INSERT", sql);
    }

    [Fact]
    public void PksGlobalMigrations_AreNotTriggeredByOwnPksMappings()
    {
        Assert.Matches(
            @"'ACCT_REPORT_MAP_OWNER';\s+IF v_table_count = 1 THEN\s+v_scoped_count := 0;",
            ReadMigration("A20260729_001__pks_scope_applicable.sql"));
    }

    [Fact]
    public void Migration_ReplacesPackagesBeforeCopyAndCommitsOnlyIdenticalMappings()
    {
        string sql = ReadMigration("V20261228_001__report_mapping_per_iddata.sql");

        // Copies next to active shared rows count twice unless every package already ignores the shared rows.
        int copy = sql.IndexOf("        ACCT_REPORT_MAP_ADOPT(company.IDDATA", StringComparison.Ordinal);
        Assert.True(sql.LastIndexOf("    patch_body('", StringComparison.Ordinal) < copy);
        Assert.InRange(
            sql.IndexOf("v_hash_before <> v_hash_after", StringComparison.Ordinal),
            copy,
            sql.LastIndexOf("COMMIT;", StringComparison.Ordinal));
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
