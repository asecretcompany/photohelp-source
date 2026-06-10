import SwiftUI
import Photos
import UIKit

struct PhotoQualityView: View {
    @State private var allIssues: [QualityEngine.QualityIssue] = []
    @State private var isScanning = false
    @State private var quickPassDone = false
    @State private var scanProgress: (current: Int, total: Int)?
    @State private var ignoredBlurryCount = 0
    @State private var ignoredEyesClosedCount = 0
    @State private var ignoredJunkCount = 0
    @State private var ignoredAccidentalCount = 0
    @State private var ignoredSmudgedCount = 0
    @State private var scanTask: Task<Void, Never>?
    @State private var hasDoneAnyScan = false

    private let engine = QualityEngine()

    // MARK: - Computed issue lists

    var blurryPhotos: [QualityEngine.QualityIssue] {
        allIssues.filter { if case .blurry = $0.issue { return true }; return false }
    }
    var eyesClosedPhotos: [QualityEngine.QualityIssue] {
        allIssues.filter { if case .eyesClosed = $0.issue { return true }; return false }
    }
    var junkPhotos: [QualityEngine.QualityIssue] {
        allIssues.filter { if case .junkUtility = $0.issue { return true }; return false }
    }
    var accidentalPhotos: [QualityEngine.QualityIssue] {
        allIssues.filter { if case .accidental = $0.issue { return true }; return false }
    }
    var smudgedPhotos: [QualityEngine.QualityIssue] {
        allIssues.filter { if case .smudged = $0.issue { return true }; return false }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isScanning && !quickPassDone {
                Spacer()
                scanningView
                Spacer()
            } else if allIssues.isEmpty && !hasDoneAnyScan {
                notYetScannedView
            } else {
                resultsView
            }
        }
        .navigationTitle("Photo Quality")
        .task {
            ignoredBlurryCount = await engine.ignoredBlurryCount
            ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
            ignoredJunkCount = await engine.ignoredJunkCount
            ignoredAccidentalCount = await engine.ignoredAccidentalCount
            ignoredSmudgedCount = await engine.ignoredSmudgedCount
        }
    }

    // MARK: - Scanning State

    private var scanningView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle())
                .scaleEffect(1.3)

            Text("Scanning your photos...")
                .font(.body)
                .foregroundColor(.secondary)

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

            Text("Find blurry photos, closed eyes, junk images, and more")
                .font(.title3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Text("Uses on-device AI to analyze your photos privately. Nothing leaves your phone.")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            privacyLabel

            Button(action: { runProgressiveScan() }) {
                HStack {
                    Image(systemName: "wand.and.sparkles")
                    Text("Scan My Photos")
                }
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.white)
                .padding()
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.red)
                .cornerRadius(12)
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
                    Section(header: Text("Blurry Photos (\(blurryPhotos.count))")) {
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
                    Section(header: Text("Eyes Closed (\(eyesClosedPhotos.count))")) {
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

                // Junk & Memes Section
                if !junkPhotos.isEmpty {
                    Section(header: Text("Junk & Memes (\(junkPhotos.count))")) {
                        ForEach(junkPhotos) { issue in
                            qualityIssueRow(issue, context: .messagingJunk)
                                .swipeActions(edge: .leading) {
                                    Button {
                                        ignoreIssue(issue, context: .messagingJunk)
                                    } label: {
                                        Label("Ignore", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }

                // Accidental Shots Section
                if !accidentalPhotos.isEmpty {
                    Section(header: Text("Accidental Shots (\(accidentalPhotos.count))")) {
                        ForEach(accidentalPhotos) { issue in
                            qualityIssueRow(issue, context: .accidentalPhotos)
                                .swipeActions(edge: .leading) {
                                    Button {
                                        ignoreIssue(issue, context: .accidentalPhotos)
                                    } label: {
                                        Label("Ignore", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }

                // Smudged Lens Section
                if !smudgedPhotos.isEmpty {
                    Section(header: Text("Smudged Lens (\(smudgedPhotos.count))")) {
                        ForEach(smudgedPhotos) { issue in
                            qualityIssueRow(issue, context: .smudgedPhotos)
                                .swipeActions(edge: .leading) {
                                    Button {
                                        ignoreIssue(issue, context: .smudgedPhotos)
                                    } label: {
                                        Label("Ignore", systemImage: "eye.slash")
                                    }
                                    .tint(.orange)
                                }
                        }
                    }
                }

                // Empty state — scan completed with no issues
                if allIssues.isEmpty && hasDoneAnyScan && !isScanning {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("No quality issues found")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            // Ignored counts
            ignoredIndicators

            // Rescan button (only when not currently scanning)
            if !isScanning {
                rescanButton
            }
        }
    }

    // MARK: - Background Scan Progress Bar

    private func qualityScanProgressBar(progress: (current: Int, total: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                .progressViewStyle(LinearProgressViewStyle(tint: .red))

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
            .foregroundColor(.red)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.05))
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
                deleteIssue(issue)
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
            + ignoredJunkCount + ignoredAccidentalCount + ignoredSmudgedCount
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
                        await engine.clearIgnoredJunk()
                        await engine.clearIgnoredAccidental()
                        await engine.clearIgnoredSmudged()
                        ignoredBlurryCount = 0
                        ignoredEyesClosedCount = 0
                        ignoredJunkCount = 0
                        ignoredAccidentalCount = 0
                        ignoredSmudgedCount = 0
                    }
                }
                .font(.subheadline)
                .foregroundColor(.orange)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Rescan Button

    private var rescanButton: some View {
        VStack(spacing: 8) {
            Divider()

            Button(action: { runProgressiveScan() }) {
                HStack {
                    Image(systemName: "wand.and.sparkles")
                    Text("Scan Again")
                }
                .font(.body)
                .fontWeight(.semibold)
                .foregroundColor(.white)
                .padding()
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.red)
                .cornerRadius(12)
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
        case .junkUtility:
            return "Junk or Meme"
        case .accidental:
            return "Accidental Shot"
        case .smudged(let confidence):
            return "Smudged Lens (\(Int(confidence * 100))% confidence)"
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
        case .junkUtility:
            return "Looks like a meme or saved image"
        case .accidental:
            return "Probably taken by accident"
        case .smudged(let confidence):
            return "The camera lens was smudged (\(Int(confidence * 100))% confidence)"
        }
    }

    /// Progressive scan: quick 200 pass → show results → full scan in background.
    private func runProgressiveScan() {
        // Cancel any existing scan
        scanTask?.cancel()

        isScanning = true
        quickPassDone = false
        hasDoneAnyScan = true
        scanProgress = nil
        allIssues = []

        scanTask = Task {
            // Phase 1: Quick pass — first 200
            await engine.scanAll(
                limit: 200,
                onItemFound: { issue in
                    Task { @MainActor in
                        if !allIssues.contains(where: { $0.id == issue.id }) {
                            allIssues.append(issue)
                            allIssues.sort { $0.score < $1.score }
                        }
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
            await engine.scanAll(
                limit: nil,
                onItemFound: { issue in
                    Task { @MainActor in
                        if !allIssues.contains(where: { $0.id == issue.id }) {
                            allIssues.append(issue)
                            allIssues.sort { $0.score < $1.score }
                        }
                    }
                },
                progressHandler: { current, total in
                    Task { @MainActor in
                        scanProgress = (current: current, total: total)
                    }
                }
            )

            // Refresh ignored counts
            let (b, e, j, a, s) = await (
                engine.ignoredBlurryCount,
                engine.ignoredEyesClosedCount,
                engine.ignoredJunkCount,
                engine.ignoredAccidentalCount,
                engine.ignoredSmudgedCount
            )
            await MainActor.run {
                ignoredBlurryCount = b
                ignoredEyesClosedCount = e
                ignoredJunkCount = j
                ignoredAccidentalCount = a
                ignoredSmudgedCount = s
                isScanning = false
                // Haptic on scan completion
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
        }
    }

    private func deleteIssue(_ issue: QualityEngine.QualityIssue) {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()

        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [issue.asset])
            if success {
                withAnimation {
                    allIssues.removeAll { $0.id == issue.id }
                }
            }
        }
    }

    private func ignoreIssue(_ issue: QualityEngine.QualityIssue, context: IgnoredAssetsStore.Context) {
        Task {
            switch context {
            case .blurryPhotos:
                await engine.ignoreBlurry(issue.asset)
                ignoredBlurryCount = await engine.ignoredBlurryCount
            case .eyesClosed:
                await engine.ignoreEyesClosed(issue.asset)
                ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
            case .messagingJunk:
                await engine.ignoreJunkUtility(issue.asset)
                ignoredJunkCount = await engine.ignoredJunkCount
            case .accidentalPhotos:
                await engine.ignoreAccidental(issue.asset)
                ignoredAccidentalCount = await engine.ignoredAccidentalCount
            case .smudgedPhotos:
                await engine.ignoreSmudged(issue.asset)
                ignoredSmudgedCount = await engine.ignoredSmudgedCount
            default:
                break
            }
            withAnimation {
                allIssues.removeAll { $0.id == issue.id }
            }
        }
    }
}
