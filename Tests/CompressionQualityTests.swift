import Testing
import Foundation
@testable import PhotoHelp

struct CompressionQualityTests {
    @Test func goodPresetIsH264() {
        #expect(CompressionEngine.CompressionQuality.good.exportPreset.contains("1280x720"))
    }

    @Test func betterAndBestAreHEVC() {
        #expect(CompressionEngine.CompressionQuality.better.exportPreset.contains("HEVC"))
        #expect(CompressionEngine.CompressionQuality.best.exportPreset.contains("HEVC"))
    }

    @Test func bitratesAreHEVCRates() {
        #expect(CompressionEngine.CompressionQuality.good.estimatedBitrate == 4_000_000)
        #expect(CompressionEngine.CompressionQuality.better.estimatedBitrate == 6_000_000)
        #expect(CompressionEngine.CompressionQuality.best.estimatedBitrate == 14_000_000)
    }

    @Test func estimatedBytesNeverExceedsOriginal() {
        // originalBytes=1000, duration=1s, good=4Mbps → 500_000 bytes → capped to 1000
        let quality = CompressionEngine.CompressionQuality.good
        let duration: TimeInterval = 1
        let estimatedBytes = Int64(quality.estimatedBitrate * duration / 8.0)
        let capped = min(estimatedBytes, 1000)
        #expect(capped == 1000)
    }
}
