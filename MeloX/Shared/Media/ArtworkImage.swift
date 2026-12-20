import Nuke
import NukeUI
import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    var aspectRatio: CGFloat = 1
    var placeholderSymbol = "music.note"

    var rowSize: CGFloat?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    var body: some View {
        #if CLARIA_PAD18
        let _ = PadMonitor.count("art")
        #endif
        Group {
            if url == nil {
                placeholder
            } else if let rowSize {
                image(for: CGSize(width: rowSize, height: rowSize))
            } else {
                GeometryReader { proxy in image(for: proxy.size) }
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }

    private func image(for size: CGSize) -> some View {
        LazyImage(
            request: imageRequest(for: size),
            transaction: Transaction(animation: imageLoadAnimation)
        ) { state in
            content(image: state.image, hasError: state.error != nil)
                .frame(width: size.width, height: size.height)
        }
        .onDisappear(rowSize != nil ? .cancel : .lowerPriority)
    }

    private func imageRequest(for size: CGSize) -> ImageRequest? {
        guard let url, size.width > 0, size.height > 0 else { return nil }

        let sourceURL: URL
        if rowSize != nil {
            let pixels = max(size.width, size.height) * displayScale
            let dimension = max(32, Int(ceil(pixels / 32)) * 32)
            sourceURL = ArtworkDataLoader.optimizedURL(url, preferredPixelSize: dimension)
        } else {
            sourceURL = url
        }
        var request = ImageRequest(url: sourceURL)
        request.thumbnail = ImageRequest.ThumbnailOptions(
            size: CGSize(
                width: max(size.width, 1),
                height: max(size.height, 1)
            ),
            contentMode: .aspectFill
        )
        return request
    }

    private var imageLoadAnimation: Animation? {
        rowSize != nil || accessibilityReduceMotion ? nil : .easeOut(duration: 0.18)
    }

    @ViewBuilder
    private func content(image: Image?, hasError: Bool) -> some View {
        if let image {
            image
                .resizable()
                .scaledToFill()
                .transition(.opacity)
        } else if rowSize != nil || hasError || url == nil {
            placeholder
        } else {
            ZStack {
                Color.secondary.opacity(0.12)
                ProgressView()
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: placeholderSymbol)
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }
}
