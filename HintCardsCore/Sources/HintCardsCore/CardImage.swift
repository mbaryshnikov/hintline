import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import SwiftUI

/// Pictures on cards: any image is reduced to a small JPEG (≤ 640 px) so iCloud stays light.
public enum CardImage {
    public static func jpeg(from data: Data, maxPixel: Int = 640) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    static func cgImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func cgImage(at url: URL?) -> CGImage? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return cgImage(data)
    }
}

/// Loads a card picture; on the iPhone the file may still be in iCloud only — then it is downloaded first.
@MainActor
final class PictureLoader: ObservableObject {
    @Published var image: CGImage?
    private var url: URL?
    private var task: Task<Void, Never>?

    func load(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        image = nil
        task?.cancel()
        guard let url else { return }
        task = Task { @MainActor [weak self] in
            for attempt in 0..<30 {                       // up to about a minute
                if Task.isCancelled { return }
                if CloudFile.isAvailable(url) {
                    var data: Data?
                    var err: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
                        data = try? Data(contentsOf: u)
                    }
                    if let data, let img = CardImage.cgImage(data) { self?.image = img; return }
                } else if attempt == 0 {
                    CloudFile.startDownload(url)
                }
                if !CloudFile.exists(url) { return }    // really gone
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

/// The card's picture, if it has one.
struct CardPicture: View {
    let url: URL?
    var maxHeight: CGFloat = 220
    @StateObject private var loader = PictureLoader()

    var body: some View {
        ZStack {
            if let img = loader.image {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Color.clear.frame(width: 1, height: 1)   // keeps onAppear firing while the picture loads
            }
        }
        .onAppear { loader.load(url) }
        .onChange(of: url) { loader.load(url) }
    }
}
