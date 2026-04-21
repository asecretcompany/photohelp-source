import SwiftUI
import Photos
import UIKit

struct PhotoQualityView: View {
    @State private var blurryPhotos: [QualityEngine.QualityIssue] = []
    @State private var eyesClosedPhotos: [QualityEngine.QualityIssue] = []
    @State private var isScanning = false
    @State private var quickPassDone = false
    @State private var scanType: ScanType?
    @State private var scanProgress: (current: Int, total: Int)?
    @State private var ignoredBlurryCount = 0
    @State private var ignoredEyesClosedCount = 0
    @State private var scanTask: Task<Void, Never>?

    private let engine = QualityEngine()

    enum ScanType: String {
        case blurry = "Blurry"
        case eyesClosed = "Eyes Closed"
    }

    var body: some View {
        VStack(spacing: 0) {
            if isScanning && !quickPassDone {
                Spacer()
                scanningView
                Spacer()
            } else if blurryPhotos.isEmpty && eyesClosedPhotos.isEmpty && scanType == nil {
                notYetScannedView
            } else {
                resultsView
            }
        }
        .navigationTitle("Photo Quality")
        .task {
            ignoredBlurryCount = await engine.ignoredBlurryCount
            ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
        }
    }

    // MARK: - Scanning State

    private var scanningView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle())
                .scaleEffect(1.3)

            if let type = scanType {
                Text("Scanning for \(type.rawValue.lowercased()) photos...")
                    .font(.body)
                    .foregroundColor(.secondary)
            }

            if let progress = scanProgress {
                Text("\(progress.current) of \(progress.total) photos analyzed")
                    .font(.caption)
                    .foregroundColor(.secondary)

                ProgressView(value: Double(progress.current), total: Double(progress.total))
                    .progressViewStyle(LinearProgressViewStyle())
                    .padding(.horizontal, 40)
            }
        }
    }

    // MARK: - Not Yet Scanned

    private var notYetScannedView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "eye.trianglebadge.exclamationmark")
                .font(.system(size: 60))
                .foregroundColor(.red)

            Text("Find blurry photos and shots where someone blinked")
                .font(.title3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Text("Uses on-device AI to analyze your photos privately. Nothing leaves your phone.")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            privacyLabel

            VStack(spacing: 12) {
                Button(action: { runProgressiveScan(type: .blurry) }) {
                    HStack {
                        Image(systemName: "camera.metering.unknown")
                        Text("Scan for Blurry Photos")
                    }
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.red)
                    .cornerRadius(12)
                }

                Button(action: { runProgressiveScan(type: .eyesClosed) }) {
                    HStack {
                        Image(systemName: "eye.slash")
                        Text("Scan for Eyes Closed")
                    }
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.orange)
                    .cornerRadius(12)
                }
            }
            .padding(.horizontal, 40)

            Text("Scans 200 photos first, then the full library.")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()
        }
    }

    // MARK: - Results View

    private var resultsView: some View {
        VStack(spacing: 0) {
            // Background scan progress bar
            if isScanning, let progress = scanProgress {
                qualityScanProgressBar(progress: progress)
            }

            // Privacy label at top of results
            privacyLabel
                .padding(.top, 8)

            List {
                // Blurry Photos Section
                if !blurryPhotos.isEmpty {
                    Section(header: blurrySectionHeader) {
                        ForEach(blurryPhotos) { issue in
                            qualityIssueRow(issue, context: .blurryPhotos)
                                .swipeActions(edge: .leading) {
                                    Button {
                                        ignoreIssue(issue, context: .blurryPhotos)
                                    } label: {
                                        Label("Ignore", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }

                // Eyes Closed Section
                if !eyesClosedPhotos.isEmpty {
                    Section(header: eyesClosedSectionHeader) {
                        ForEach(eyesClosedPhotos) { issue in
                            qualityIssueRow(issue, context: .eyesClosed)
                                .swipeActions(edge: .leading) {
                                    Button {
                                        ignoreIssue(issue, context: .eyesClosed)
                                    } label: {
                                        Label("Ignore", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }

                // Empty state for individual sections
                if blurryPhotos.isEmpty && scanType != nil && !isScanning {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("No blurry photos found")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if eyesClosedPhotos.isEmpty && scanType != nil && !isScanning {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("No eyes-closed photos found")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            // Ignored counts
            ignoredIndicators

            // Rescan buttons (only when not currently scanning)
            if !isScanning {
                rescanButtons
            }
        }
    }

    // MARK: - Background Scan Progress Bar

    private func qualityScanProgressBar(progress: (current: Int, total: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                .progressViewStyle(LinearProgressViewStyle(tint: scanType == .blurry ? .red : .orange))

            Text("\(progress.current)/\(progress.total)")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()

            Button("Skip") {
                scanTask?.cancel()
                scanTask = nil
                isScanning = false
            }
            .font(.caption)
            .fontWeight(.medium)
            .foregroundColor(scanType == .blurry ? .red : .orange)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background((scanType == .blurry ? Color.red : Color.orange).opacity(0.05))
    }

    // MARK: - Section Headers

    private var blurrySectionHeader: some View {
        Text("Blurry Photos (\(blurryPhotos.count))")
    }

    private var eyesClosedSectionHeader: some View {
        Text("Eyes Closed (\(eyesClosedPhotos.count))")
    }

    // MARK: - Issue Row

    private func qualityIssueRow(_ issue: QualityEngine.QualityIssue, context: IgnoredAssetsStore.Context) -> some View {
        HStack(spacing: 12) {
            AssetThumbnailView(asset: issue.asset)
                .frame(width: 70, height: 70)
                .clipped()
                .cornerRadius(8)
                .assetPreview(for: issue.asset)

            VStack(alignment: .leading, spacing: 4) {
                Text(issueLabel(issue))
                    .font(.headline)

                Text(issueDescription(issue))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Ignore button
            Button(action: {
                ignoreIssue(issue, context: context)
            }) {
                Image(systemName: "eye.slash")
                    .font(.body)
                    .foregroundColor(.orange)
                    .padding(8)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(8)
            }

            // Delete button — icon + label, 60pt target
            Button(role: .destructive, action: {
                deleteIssue(issue, context: context)
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                    Text("Delete")
                }
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minWidth: 60, minHeight: 44)
                .background(Color.red.opacity(0.1))
                .cornerRadius(8)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Ignored Indicators

    @ViewBuilder
    private var ignoredIndicators: some View {
        let totalIgnored = ignoredBlurryCount + ignoredEyesClosedCount
        if totalIgnored > 0 {
            HStack {
                Image(systemName: "eye.slash")
                    .foregroundColor(.orange)
                Text("\(totalIgnored) photo\(totalIgnored == 1 ? "" : "s") ignored")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Clear All") {
                    Task {
                        await engine.clearIgnoredBlurry()
                        await engine.clearIgnoredEyesClosed()
                        ignoredBlurryCount = 0
                        ignoredEyesClosedCount = 0
                    }
                }
                .font(.subheadline)
                .foregroundColor(.orange)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Rescan Buttons

    private var rescanButtons: some View {
        VStack(spacing: 8) {
            Divider()

            HStack(spacing: 12) {
                Button(action: { runProgressiveScan(type: .blurry) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.metering.unknown")
                        Text("Rescan Blurry")
                    }
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.red)
                    .cornerRadius(12)
                }

                Button(action: { runProgressiveScan(type: .eyesClosed) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash")
                        Text("Rescan Eyes")
                    }
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.orange)
                    .cornerRadius(12)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .background(Color(.systemBackground))
    }

    // MARK: - Privacy Label

    private var privacyLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.caption)
                .foregroundColor(.green)
            Text("Analyzed privately on your device. Nothing leaves your phone.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal)
    }

    // MARK: - Helpers

    private func issueLabel(_ issue: QualityEngine.QualityIssue) -> String {
        switch issue.issue {
        case .blurry(let severity):
            return severity.rawValue
        case .eyesClosed(let faceCount):
            return faceCount == 1 ? "Eyes Closed" : "\(faceCount) faces — eyes closed"
        }
    }

    private func issueDescription(_ issue: QualityEngine.QualityIssue) -> String {
        switch issue.issue {
        case .blurry(let severity):
            switch severity {
            case .veryBlurry:
                return "This photo is significantly out of focus"
            case .slightlySoft:
                return "This photo is slightly soft or motion-blurred"
            }
        case .eyesClosed(let faceCount):
            if faceCount == 1 {
                return "Someone has their eyes closed in this photo"
            } else {
                return "\(faceCount) people have their eyes closed"
            }
        }
    }

    /// Progressive scan: quick 200 pass → show results → full scan in background.
    private func runProgressiveScan(type: ScanType) {
        // Cancel any existing scan
        scanTask?.cancel()

        isScanning = true
        quickPassDone = false
        scanType = type
        scanProgress = nil

        scanTask = Task {
            switch type {
            case .blurry:
                blurryPhotos = []
                // Phase 1: Quick pass — first 200
                await engine.scanForBlurry(
                    limit: 200,
                    onItemFound: { issue in
                        Task { @MainActor in
                            blurryPhotos.append(issue)
                            blurryPhotos.sort { $0.score < $1.score }
                        }
                    },
                    progressHandler: { current, total in
                        Task { @MainActor in
                            scanProgress = (current: current, total: total)
                        }
                    }
                )

                // Show results and start full scan
                await MainActor.run { quickPassDone = true }
                guard !Task.isCancelled else { return }

                // Phase 2: Full scan
                await engine.scanForBlurry(
                    limit: nil,
                    onItemFound: { issue in
                        Task { @MainActor in
                            // Deduplicate — some may already be found
                            if !self.blurryPhotos.contains(where: { $0.id == issue.id }) {
                                self.blurryPhotos.append(issue)
                                self.blurryPhotos.sort { $0.score < $1.score }
                            }
                        }
                    },
                    progressHandler: { current, total in
                        Task { @MainActor in
                            scanProgress = (current: current, total: total)
                        }
                    }
                )
                ignoredBlurryCount = await engine.ignoredBlurryCount

            case .eyesClosed:
                eyesClosedPhotos = []
                // Phase 1: Quick pass — first 200
                await engine.scanForEyesClosed(
                    limit: 200,
                    onItemFound: { issue in
                        Task { @MainActor in
                            eyesClosedPhotos.append(issue)
                            eyesClosedPhotos.sort { $0.score < $1.score }
                        }
                    },
                    progressHandler: { current, total in
                        Task { @MainActor in
                            scanProgress = (current: current, total: total)
                        }
                    }
                )

                // Show results and start full scan
                await MainActor.run { quickPassDone = true }
                guard !Task.isCancelled else { return }

                // Phase 2: Full scan
                await engine.scanForEyesClosed(
                    limit: nil,
                    onItemFound: { issue in
                        Task { @MainActor in
                            if !self.eyesClosedPhotos.contains(where: { $0.id == issue.id }) {
                                self.eyesClosedPhotos.append(issue)
                                self.eyesClosedPhotos.sort { $0.score < $1.score }
                            }
                        }
                    },
                    progressHandler: { current, total in
                        Task { @MainActor in
                            scanProgress = (current: current, total: total)
                        }
                    }
                )
                ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
            }

            await MainActor.run {
                isScanning = false
                // Haptic on scan completion
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
        }
    }

    private func deleteIssue(_ issue: QualityEngine.QualityIssue, context: IgnoredAssetsStore.Context) {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()

        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [issue.asset])
            if success {
                withAnimation {
                    switch context {
                    case .blurryPhotos:
                        blurryPhotos.removeAll { $0.id == issue.id }
                    case .eyesClosed:
                        eyesClosedPhotos.removeAll { $0.id == issue.id }
                    default:
                        break
                    }
                }
            }
        }
    }

    private func ignoreIssue(_ issue: QualityEngine.QualityIssue, context: IgnoredAssetsStore.Context) {
        Task {
            switch context {
            case .blurryPhotos:
                await engine.ignoreBlurry(issue.asset)
                withAnimation {
                    blurryPhotos.removeAll { $0.id == issue.id }
                }
                ignoredBlurryCount = await engine.ignoredBlurryCount
            case .eyesClosed:
                await engine.ignoreEyesClosed(issue.asset)
                withAnimation {
                    eyesClosedPhotos.removeAll { $0.id == issue.id }
                }
                ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
            default:
                break
            }
        }
    }
}
