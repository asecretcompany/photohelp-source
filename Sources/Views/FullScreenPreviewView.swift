import SwiftUI
import Photos
import AVKit

// MARK: - Full Screen Preview View

/// A full-screen preview for photos and videos triggered by long-press.
/// Supports pinch-to-zoom for photos and inline video playback.
struct FullScreenPreviewView: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss

    @State private var fullImage: UIImage?
    @State private var player: AVPlayer?
    @State private var currentScale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if asset.mediaType == .video {
                videoPreview
            } else {
                photoPreview
            }

            // Close button
            VStack {
                HStack {
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(.white.opacity(0.85))
                            .shadow(radius: 4)
                    }
                    .padding()
                }
                Spacer()
            }
            .opacity(showControls ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: showControls)

            // Asset info bar at bottom
            VStack {
                Spacer()
                assetInfoBar
                    .opacity(showControls ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: showControls)
            }
        }
        .statusBarHidden(!showControls)
        .offset(y: dragOffset.height)
        .opacity(dragDismissOpacity)
        .gesture(dismissDragGesture)
        .onAppear { loadAsset() }
        .onDisappear { player?.pause() }
    }

    // MARK: - Photo Preview

    private var photoPreview: some View {
        Group {
            if let image = fullImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(currentScale)
                    .offset(x: offset.width, y: offset.height)
                    .gesture(zoomGesture)
                    .gesture(panGesture)
                    .onTapGesture {
                        withAnimation { showControls.toggle() }
                    }
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.3)) {
                            if currentScale > 1.1 {
                                currentScale = 1.0
                                lastScale = 1.0
                                offset = .zero
                                lastOffset = .zero
                            } else {
                                currentScale = 3.0
                                lastScale = 3.0
                            }
                        }
                    }
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(1.5)
            }
        }
    }

    // MARK: - Video Preview

    private var videoPreview: some View {
        Group {
            if let player = player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation { showControls.toggle() }
                    }
            } else {
                VStack(spacing: 16) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.5)
                    Text("Loading video...")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.7))
                }
            }
        }
    }

    // MARK: - Asset Info Bar

    private var assetInfoBar: some View {
        HStack(spacing: 12) {
            // Media type icon
            Image(systemName: asset.mediaType == .video ? "video.fill" : "photo.fill")
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))

            // Dimensions
            Text("\(asset.pixelWidth) × \(asset.pixelHeight)")
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))

            // Duration for videos
            if asset.mediaType == .video {
                let minutes = Int(asset.duration / 60)
                let seconds = Int(asset.duration.truncatingRemainder(dividingBy: 60))
                Text("·  \(minutes):\(String(format: "%02d", seconds))")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }

            // Date
            if let date = asset.creationDate {
                Text("·  \(date, style: .date)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }

            Spacer()
        }
        .padding()
        .background(
            LinearGradient(
                colors: [.black.opacity(0.6), .clear],
                startPoint: .bottom,
                endPoint: .top
            )
            .ignoresSafeArea()
        )
    }

    // MARK: - Gestures

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let newScale = lastScale * value
                currentScale = max(1.0, min(newScale, 8.0))
            }
            .onEnded { value in
                lastScale = currentScale
                if currentScale < 1.05 {
                    withAnimation(.spring(response: 0.3)) {
                        currentScale = 1.0
                        lastScale = 1.0
                        offset = .zero
                        lastOffset = .zero
                    }
                }
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard currentScale > 1.05 else { return }
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }

    private var dismissDragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard currentScale <= 1.05 else { return }
                if abs(value.translation.height) > abs(value.translation.width) {
                    dragOffset = CGSize(width: 0, height: value.translation.height)
                }
            }
            .onEnded { value in
                guard currentScale <= 1.05 else { return }
                if abs(value.translation.height) > 120 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.3)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private var dragDismissOpacity: Double {
        let progress = abs(dragOffset.height) / 300.0
        return 1.0 - min(progress, 0.5)
    }

    // MARK: - Asset Loading

    private func loadAsset() {
        if asset.mediaType == .video {
            loadVideo()
        } else {
            loadFullImage()
        }
    }

    private func loadFullImage() {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.isSynchronous = false

        let targetSize = CGSize(
            width: CGFloat(asset.pixelWidth),
            height: CGFloat(asset.pixelHeight)
        )

        manager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        ) { result, info in
            if let result = result {
                DispatchQueue.main.async {
                    self.fullImage = result
                }
            }
        }
    }

    private func loadVideo() {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat

        PHImageManager.default().requestPlayerItem(
            forVideo: asset,
            options: options
        ) { playerItem, _ in
            if let playerItem = playerItem {
                DispatchQueue.main.async {
                    let avPlayer = AVPlayer(playerItem: playerItem)
                    self.player = avPlayer
                    avPlayer.play()
                }
            }
        }
    }
}

// MARK: - Preview Modifier

/// A view modifier that adds long-press-to-preview to any thumbnail view.
struct AssetPreviewModifier: ViewModifier {
    let asset: PHAsset
    @State private var showPreview = false

    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: 0.4) {
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
                showPreview = true
            }
            .fullScreenCover(isPresented: $showPreview) {
                FullScreenPreviewView(asset: asset)
            }
    }
}

extension View {
    /// Adds long-press-to-preview for a PHAsset.
    func assetPreview(for asset: PHAsset) -> some View {
        modifier(AssetPreviewModifier(asset: asset))
    }
}
