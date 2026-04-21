import SwiftUI
import Photos
import UIKit

struct ScreenshotPurgeView: View {
    // State managed by view (engine is now an actor, not ObservableObject)
    @State private var receipts: [ScreenshotEngine.CategorizedScreenshot] = []
    @State private var junk: [ScreenshotEngine.CategorizedScreenshot] = []
    @State private var uncategorized: [ScreenshotEngine.CategorizedScreenshot] = []
    @State private var totalScreenshotBytes: Int64 = 0
    @State private var ignoredCount = 0

    @State private var isScanning = false
    @State private var quickPassDone = false
    @State private var scanProgress: (current: Int, total: Int)?
    @State private var scanTask: Task<Void, Never>?

    @State private var selectedTab: ScreenshotEngine.Category = .junk
    @State private var selectedAssets: Set<String> = []
    @State private var showDeleteSuccess = false
    @State private var lastDeletedCount = 0

    private let engine = ScreenshotEngine()

    var body: some View {
        VStack(spacing: 0) {
            if isScanning && !quickPassDone {
                Spacer()
                scanningView
                Spacer()
            } else if receipts.isEmpty && junk.isEmpty && uncategorized.isEmpty {
                if totalScreenshotBytes == 0 && !isScanning {
                    emptyOrNotScannedView
                } else {
                    allCleanView
                }
            } else {
                resultsView
            }
        }
        .navigationTitle("Screenshots")
        .overlay(alignment: .bottom) {
            if showDeleteSuccess {
                deleteSuccessBanner
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Scanning State

    private var scanningView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle())
                .scaleEffect(1.3)

            if let progress = scanProgress {
                Text("Scanning screenshot \(progress.current) of \(progress.total)...")
                    .font(.body)
                    .foregroundColor(.secondary)

                ProgressView(value: Double(progress.current), total: Double(progress.total))
                    .progressViewStyle(LinearProgressViewStyle())
                    .padding(.horizontal, 40)
            } else {
                Text("Preparing scan...")
                    .font(.body)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Background Scan Progress Bar

    private func scanProgressBar(progress: (current: Int, total: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(progress.current), total: Double(max(progress.total, 1)))
                .progressViewStyle(LinearProgressViewStyle(tint: .indigo))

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
            .foregroundColor(.indigo)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.indigo.opacity(0.05))
    }

    // MARK: - Not Yet Scanned / No Screenshots

    private var emptyOrNotScannedView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "camera.viewfinder")
                .font(.system(size: 60))
                .foregroundColor(.indigo)

            Text("Find and sort your screenshots")
                .font(.title3)
                .multilineTextAlignment(.center)

            Text("We'll use on-device text recognition to automatically sort screenshots into receipts, junk, and everything else.")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            privacyLabel

            Button(action: { runProgressiveScan() }) {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text("Scan Screenshots")
                }
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.white)
                .padding()
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.indigo)
                .cornerRadius(12)
            }
            .padding(.horizontal, 40)

            Spacer()
        }
    }

    // MARK: - All Clean

    private var allCleanView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .foregroundColor(.green)
            Text("No screenshots found!")
                .font(.title2)
            Text("Your library is screenshot-free.")
                .font(.body)
                .foregroundColor(.secondary)
            Spacer()
        }
    }

    // MARK: - Results View

    private var resultsView: some View {
        VStack(spacing: 0) {
            // Background scan progress bar
            if isScanning, let progress = scanProgress {
                scanProgressBar(progress: progress)
            }

            // Summary banner
            summaryBanner
                .padding(.horizontal)
                .padding(.top, 8)

            // Privacy label
            privacyLabel
                .padding(.top, 4)

            // Ignored count indicator
            if ignoredCount > 0 {
                ignoredIndicator
                    .padding(.horizontal)
                    .padding(.top, 8)
            }

            // Segmented picker
            Picker("Category", selection: $selectedTab) {
                Text("Receipts (\(receipts.count))")
                    .tag(ScreenshotEngine.Category.receipts)
                Text("Junk (\(junk.count))")
                    .tag(ScreenshotEngine.Category.junk)
                Text("Other (\(uncategorized.count))")
                    .tag(ScreenshotEngine.Category.uncategorized)
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(.horizontal)
            .padding(.top, 12)

            // Select All / Deselect All
            HStack {
                let currentItems = itemsForCurrentTab
                let allSelected = !currentItems.isEmpty &&
                    currentItems.allSatisfy { selectedAssets.contains($0.id) }

                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected {
                        for item in currentItems {
                            selectedAssets.remove(item.id)
                        }
                    } else {
                        for item in currentItems {
                            selectedAssets.insert(item.id)
                        }
                    }
                }
                .font(.subheadline)
                .foregroundColor(.indigo)

                Spacer()

                if !selectedAssets.isEmpty {
                    let selectedInTab = itemsForCurrentTab.filter { selectedAssets.contains($0.id) }
                    if !selectedInTab.isEmpty {
                        Text("\(selectedInTab.count) selected")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            // Hint text for the Junk tab
            if selectedTab == .junk && !junk.isEmpty {
                HStack {
                    Image(systemName: "lightbulb.fill")
                        .foregroundColor(.orange)
                        .font(.caption)
                    Text("These screenshots have little or no useful text — usually safe to delete.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal)
                .padding(.top, 4)
            }

            // Photo grid
            ScrollView {
                LazyVGrid(columns: [
                    GridItem(.adaptive(minimum: 100), spacing: 4)
                ], spacing: 4) {
                    ForEach(itemsForCurrentTab) { item in
                        screenshotGridItem(item)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }

            // Bottom action bar
            if !selectedAssets.isEmpty {
                let selectedInTab = itemsForCurrentTab.filter { selectedAssets.contains($0.id) }
                if !selectedInTab.isEmpty {
                    bottomActionBar(count: selectedInTab.count, items: selectedInTab)
                }
            }
        }
    }

    // MARK: - Grid Item

    private func screenshotGridItem(_ item: ScreenshotEngine.CategorizedScreenshot) -> some View {
        let isSelected = selectedAssets.contains(item.id)

        return Button(action: {
            withAnimation(.easeInOut(duration: 0.15)) {
                if isSelected {
                    selectedAssets.remove(item.id)
                } else {
                    selectedAssets.insert(item.id)
                }
            }
        }) {
            ZStack(alignment: .topTrailing) {
                AssetThumbnailView(asset: item.asset)
                    .frame(minHeight: 100)
                    .clipped()
                    .cornerRadius(8)

                // Selection checkmark
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .background(Circle().fill(Color.indigo).frame(width: 24, height: 24))
                        .padding(6)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.indigo : Color.clear, lineWidth: 3)
            )
        }
        .contextMenu {
            Button(role: .destructive) {
                deleteScreenshots([item])
            } label: {
                Label("Delete", systemImage: "trash")
            }

            Button {
                Task {
                    await engine.ignoreScreenshot(item.asset)
                    withAnimation { removeFromBuckets(item.asset) }
                    ignoredCount = await engine.ignoredCount
                }
            } label: {
                Label("Ignore", systemImage: "eye.slash")
            }
        }
    }

    // MARK: - Summary Banner

    private var summaryBanner: some View {
        let totalCount = receipts.count + junk.count + uncategorized.count
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        let sizeString = formatter.string(fromByteCount: totalScreenshotBytes)

        return VStack(spacing: 4) {
            Text("\(totalCount) screenshots using \(sizeString)")
                .font(.headline)
            Text("\(junk.count) look like junk, \(receipts.count) look like receipts")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.indigo.opacity(0.08))
        .cornerRadius(12)
    }

    // MARK: - Privacy Label

    private var privacyLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.caption)
                .foregroundColor(.green)
            Text("Text is analyzed privately on your device. Nothing leaves your phone.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal)
    }

    // MARK: - Ignored Indicator

    private var ignoredIndicator: some View {
        HStack {
            Image(systemName: "eye.slash")
                .foregroundColor(.orange)
            Text("\(ignoredCount) screenshot\(ignoredCount == 1 ? "" : "s") ignored")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Button("Clear All") {
                Task {
                    await engine.clearIgnored()
                    ignoredCount = 0
                    runProgressiveScan()
                }
            }
            .font(.subheadline)
            .foregroundColor(.orange)
        }
    }

    // MARK: - Bottom Action Bar

    private func bottomActionBar(count: Int, items: [ScreenshotEngine.CategorizedScreenshot]) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                // Ignore button
                Button(action: {
                    Task {
                        for item in items {
                            await engine.ignoreScreenshot(item.asset)
                            selectedAssets.remove(item.id)
                        }
                        withAnimation {
                            for item in items {
                                removeFromBuckets(item.asset)
                            }
                        }
                        ignoredCount = await engine.ignoredCount
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.slash")
                        Text("Ignore")
                    }
                    .font(.body)
                    .foregroundColor(.orange)
                    .padding()
                    .frame(minHeight: 60)
                    .frame(maxWidth: .infinity)
                    .background(Color.orange.opacity(0.1))
                    .cornerRadius(12)
                }

                // Delete button
                Button(role: .destructive) {
                    deleteScreenshots(items)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash")
                        Text("Delete \(count)")
                    }
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(minHeight: 60)
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .cornerRadius(12)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.systemBackground))
        }
    }

    // MARK: - Delete Success Banner

    private var deleteSuccessBanner: some View {
        HStack {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
            Text("\(lastDeletedCount) screenshot\(lastDeletedCount == 1 ? "" : "s") deleted")
                .font(.subheadline)
                .fontWeight(.medium)
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(12)
        .padding(.bottom, 80)
    }

    // MARK: - Helpers

    private var itemsForCurrentTab: [ScreenshotEngine.CategorizedScreenshot] {
        switch selectedTab {
        case .receipts: return receipts
        case .junk: return junk
        case .uncategorized: return uncategorized
        }
    }

    private func removeFromBuckets(_ asset: PHAsset) {
        receipts.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
        junk.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
        uncategorized.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
    }

    private func appendResult(_ item: ScreenshotEngine.CategorizedScreenshot) {
        totalScreenshotBytes += item.sizeInBytes
        switch item.category {
        case .receipts:
            receipts.append(item)
            receipts.sort { $0.sizeInBytes > $1.sizeInBytes }
        case .junk:
            junk.append(item)
            junk.sort { $0.sizeInBytes > $1.sizeInBytes }
        case .uncategorized:
            uncategorized.append(item)
            uncategorized.sort { $0.sizeInBytes > $1.sizeInBytes }
        }
    }

    /// Progressive scan: quick 200 pass → show results → full scan in background.
    private func runProgressiveScan() {
        scanTask?.cancel()

        isScanning = true
        quickPassDone = false
        scanProgress = nil
        receipts = []
        junk = []
        uncategorized = []
        totalScreenshotBytes = 0

        scanTask = Task {
            // Phase 1: Quick pass — first 200
            await engine.scanScreenshots(
                limit: 200,
                onItemFound: { item in
                    Task { @MainActor in
                        appendResult(item)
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
            await engine.scanScreenshots(
                limit: nil,
                onItemFound: { item in
                    Task { @MainActor in
                        // Deduplicate — some may already be found in phase 1
                        let isDuplicate = self.receipts.contains { $0.id == item.id }
                            || self.junk.contains { $0.id == item.id }
                            || self.uncategorized.contains { $0.id == item.id }
                        if !isDuplicate {
                            self.appendResult(item)
                        }
                    }
                },
                progressHandler: { current, total in
                    Task { @MainActor in
                        scanProgress = (current: current, total: total)
                    }
                }
            )

            await MainActor.run {
                ignoredCount = 0
                isScanning = false
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
            let count = await engine.ignoredCount
            await MainActor.run { ignoredCount = count }
        }
    }

    private func deleteScreenshots(_ items: [ScreenshotEngine.CategorizedScreenshot]) {
        let assets = items.map { $0.asset }
        let count = assets.count

        // Haptic on destructive action
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()

        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: assets)
            if success {
                // Remove from UI instantly
                for item in items {
                    removeFromBuckets(item.asset)
                    selectedAssets.remove(item.id)
                }

                // Show success banner and auto-advance to next tab
                lastDeletedCount = count
                withAnimation { showDeleteSuccess = true }

                // Auto-advance to next non-empty tab after a short delay
                try? await Task.sleep(nanoseconds: 1_200_000_000) // 1.2 seconds

                withAnimation {
                    showDeleteSuccess = false
                    advanceToNextNonEmptyTab()
                }
            }
        }
    }

    /// Advances the selected tab to the next non-empty category.
    private func advanceToNextNonEmptyTab() {
        let currentItems = itemsForCurrentTab
        guard currentItems.isEmpty else { return } // Still has items, don't advance

        let tabOrder: [ScreenshotEngine.Category] = [.junk, .receipts, .uncategorized]
        guard let currentIndex = tabOrder.firstIndex(of: selectedTab) else { return }

        // Find next non-empty tab (wrapping around)
        for offset in 1..<tabOrder.count {
            let nextIndex = (currentIndex + offset) % tabOrder.count
            let nextTab = tabOrder[nextIndex]
            switch nextTab {
            case .receipts where !receipts.isEmpty,
                 .junk where !junk.isEmpty,
                 .uncategorized where !uncategorized.isEmpty:
                selectedTab = nextTab
                return
            default:
                continue
            }
        }
    }
}
