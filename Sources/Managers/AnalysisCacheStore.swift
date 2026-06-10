import SwiftData
import Foundation

@Model
final class AssetAnalysisRecord {
    @Attribute(.unique) var key: String       // asset.localIdentifier
    var modificationDate: Date?               // staleness: if nil or different, re-run analysis
    var featurePrint: Data?                   // raw Float32 vector bytes
    var featurePrintCount: Int?               // number of Float32 elements
    var blurVariance: Float?
    var aestheticsScore: Float?               // from CalculateImageAestheticsScoresRequest
    var isUtility: Bool?                      // true = utility/junk according to aesthetics model
    var faceCaptureQuality: Float?            // max across all detected faces; nil = no faces

    init(key: String) {
        self.key = key
    }
}

/// Sendable snapshot of the cache fields that can cross actor boundaries.
struct CachedAnalysis: Sendable {
    var modificationDate: Date?
    var featurePrint: Data?
    var featurePrintCount: Int?
    var blurVariance: Float?
    var aestheticsScore: Float?
    var isUtility: Bool?
    var faceCaptureQuality: Float?
}

@ModelActor
actor AnalysisCacheStore {

    static let shared: AnalysisCacheStore = {
        let schema = Schema([AssetAnalysisRecord.self])
        let config = ModelConfiguration(
            "analysis",
            schema: schema,
            url: URL.applicationSupportDirectory.appendingPathComponent("PhotoHelp/analysis.store"),
            cloudKitDatabase: .none
        )
        let container = try! ModelContainer(for: schema, configurations: config)
        return AnalysisCacheStore(modelContainer: container)
    }()

    /// Returns a fresh CachedAnalysis if present and not stale (modificationDate matches).
    /// Returning a Sendable value type avoids crossing actor boundaries with the @Model object.
    func cachedAnalysis(for assetID: String, modificationDate: Date?) -> CachedAnalysis? {
        let descriptor = FetchDescriptor<AssetAnalysisRecord>(
            predicate: #Predicate { $0.key == assetID }
        )
        guard let record = try? modelContext.fetch(descriptor).first else { return nil }
        // Stale if modification date doesn't match.
        // Optional == Optional: nil==nil → equal (pass), nil!=non-nil → stale (evict).
        guard record.modificationDate == modificationDate else { return nil }
        return CachedAnalysis(
            modificationDate: record.modificationDate,
            featurePrint: record.featurePrint,
            featurePrintCount: record.featurePrintCount,
            blurVariance: record.blurVariance,
            aestheticsScore: record.aestheticsScore,
            isUtility: record.isUtility,
            faceCaptureQuality: record.faceCaptureQuality
        )
    }

    /// Inserts or updates an analysis record.
    func upsert(_ analysis: CachedAnalysis, key: String) {
        let descriptor = FetchDescriptor<AssetAnalysisRecord>(
            predicate: #Predicate { $0.key == key }
        )
        let existing = (try? modelContext.fetch(descriptor).first)
        if let record = existing {
            // Merge in place — only overwrite fields that the incoming analysis actually set,
            // so a partial write (e.g. QualityEngine writing blurVariance with featurePrint: nil)
            // does not clobber previously-stored fields.
            if let v = analysis.modificationDate  { record.modificationDate = v }
            if let v = analysis.featurePrint       { record.featurePrint = v }
            if let v = analysis.featurePrintCount  { record.featurePrintCount = v }
            if let v = analysis.blurVariance       { record.blurVariance = v }
            if let v = analysis.aestheticsScore    { record.aestheticsScore = v }
            if let v = analysis.isUtility          { record.isUtility = v }
            if let v = analysis.faceCaptureQuality { record.faceCaptureQuality = v }
        } else {
            let record = AssetAnalysisRecord(key: key)
            record.modificationDate = analysis.modificationDate
            record.featurePrint = analysis.featurePrint
            record.featurePrintCount = analysis.featurePrintCount
            record.blurVariance = analysis.blurVariance
            record.aestheticsScore = analysis.aestheticsScore
            record.isUtility = analysis.isUtility
            record.faceCaptureQuality = analysis.faceCaptureQuality
            modelContext.insert(record)
        }
        try? modelContext.save()
    }

    /// Removes records for assets no longer in the library.
    func pruneStale(validIdentifiers: Set<String>) {
        let descriptor = FetchDescriptor<AssetAnalysisRecord>()
        guard let all = try? modelContext.fetch(descriptor) else { return }
        for record in all where !validIdentifiers.contains(record.key) {
            modelContext.delete(record)
        }
        try? modelContext.save()
    }
}
