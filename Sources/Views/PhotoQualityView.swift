import SwiftUI
import Photos
import UIKit

struct PhotoQualityView: View {
    @State private var blurryPhotos: [QualityEngine.QualityIssue] = []
    @State private var eyesClosedPhotos: [QualityEngine.QualityIssue] = []
    @State private var isScanning = false
    @State private var scanType: ScanType?
    @State private var scanProgress: (current: Int, total: Int)?
    @State private var blurryScanCount = 200
    @State private var eyesClosedScanCount = 200
    @State private var showScanAllAlert = false
    @State private var scanAllTarget: ScanType?
    @State private var ignoredBlurryCount = 0
    @State private var ignoredEyesClosedCount = 0

    private let engine = QualityEngine()

    enum ScanType: String {
        case blurry = "Blurry"
        case eyesClosed = "Eyes Closed"
    }

    var body: some View {
        VStack(spacing: 0) {
            if isScanning {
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
        .alert("Scan All Photos?", isPresented: $showScanAllAlert) {
            Button("Scan All", role: .destructive) {
                if let target = scanAllTarget {
                    runScan(type: target, limit: nil)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Scanning your entire library is processor-intensive and will drain your battery. We recommend plugging in your device before continuing.")
        }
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
                Button(action: { runScan(type: .blurry, limit: 200) }) {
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

                Button(action: { runScan(type: .eyesClosed, limit: 200) }) {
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

            Text("Scans your most recent 200 photos first.")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()
        }
    }

    // MARK: - Results View

    private var resultsView: some View {
        VStack(spacing: 0) {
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
                if blurryPhotos.isEmpty && scanType != nil {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("No blurry photos found in the last \(blurryScanCount) photos")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if eyesClosedPhotos.isEmpty && scanType != nil {
                    Section {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("No eyes-closed photos found in the last \(eyesClosedScanCount) photos")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            // Ignored counts
            ignoredIndicators

            // Bottom action buttons
            bottomButtons
        }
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

    // MARK: - Bottom Buttons

    private var bottomButtons: some View {
        VStack(spacing: 8) {
            Divider()

            HStack(spacing: 12) {
                Button(action: { runScan(type: .blurry, limit: blurryScanCount) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.metering.unknown")
                        Text("Scan Blurry")
                    }
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(isScanning ? Color.gray : Color.red)
                    .cornerRadius(12)
                }
                .disabled(isScanning)

                Button(action: { runScan(type: .eyesClosed, limit: eyesClosedScanCount) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash")
                        Text("Scan Eyes")
                    }
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(isScanning ? Color.gray : Color.orange)
                    .cornerRadius(12)
                }
                .disabled(isScanning)
            }
            .padding(.horizontal)

            // Scan More / Scan All row
            HStack {
                Button("Scan More (+200)") {
                    if let type = scanType {
                        switch type {
                        case .blurry: blurryScanCount += 200
                        case .eyesClosed: eyesClosedScanCount += 200
                        }
                        runScan(type: type, limit: type == .blurry ? blurryScanCount : eyesClosedScanCount)
                    }
                }
                .font(.subheadline)
                .foregroundColor(.indigo)
                .disabled(isScanning || scanType == nil)

                Spacer()

                Button("Scan All Photos") {
                    scanAllTarget = scanType ?? .blurry
                    showScanAllAlert = true
                }
                .font(.subheadline)
                .foregroundColor(.red)
                .disabled(isScanning)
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

    private func runScan(type: ScanType, limit: Int?) {
        isScanning = true
        scanType = type
        scanProgress = nil

        Task {
            switch type {
            case .blurry:
                blurryPhotos = []
                await engine.scanForBlurry(
                    limit: limit,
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
                ignoredBlurryCount = await engine.ignoredBlurryCount

            case .eyesClosed:
                eyesClosedPhotos = []
                await engine.scanForEyesClosed(
                    limit: limit,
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
                ignoredEyesClosedCount = await engine.ignoredEyesClosedCount
            }

            isScanning = false

            // Haptic on scan completion
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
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
