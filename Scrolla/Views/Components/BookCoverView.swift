import SwiftUI
import UIKit

@MainActor
private enum CoverImageCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        return c
    }()

    static func cachedImage(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        return cache.object(forKey: url.path as NSString)
    }

    static func loadAsync(url: URL?) async -> UIImage? {
        guard let url else { return nil }
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let loaded: UIImage? = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { return nil }
            if image.size.width > 360 || image.size.height > 510 {
                return image.preparingThumbnail(of: CGSize(width: 240, height: 340)) ?? image
            }
            return image
        }.value
        if let loaded {
            cache.setObject(loaded, forKey: key)
        }
        return loaded
    }
}

struct BookCoverView: View {
    let title: String
    let author: String
    let coverURL: URL?
    var remoteCoverURL: URL? = nil
    var cornerRadius: CGFloat = 10

    @State private var loadedImage: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let uiImage = loadedImage ?? CoverImageCache.cachedImage(for: coverURL) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else if let remoteCoverURL {
                    AsyncImage(url: remoteCoverURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        default:
                            generatedCover(size: geo.size)
                        }
                    }
                } else {
                    generatedCover(size: geo.size)
                }

                // Subtle book spine highlight on the left edge
                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [.black.opacity(0.24), .white.opacity(0.06), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: max(5, geo.size.width * 0.065))
                    Spacer()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.14), radius: 7, x: 0, y: 4)
        .task(id: coverURL) {
            if loadedImage == nil, let img = await CoverImageCache.loadAsync(url: coverURL) {
                loadedImage = img
            }
        }
    }

    @ViewBuilder
    private func generatedCover(size: CGSize) -> some View {
        let palette = coverGradient(for: title)
        let motifIndex = abs(title.hashValue) % 3
        let w = size.width

        ZStack(alignment: .topLeading) {
            LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)

            // Editorial geometric accents inspired by minimalist book design
            if motifIndex == 0 {
                // Moon & horizon lines
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: w * 0.22, height: w * 0.22)
                    .offset(x: w * 0.66, y: w * 0.14)

                VStack(spacing: w * 0.1) {
                    Spacer()
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                }
                .padding(.bottom, w * 0.28)
            } else if motifIndex == 1 {
                // Constellation lines
                Path { path in
                    path.move(to: CGPoint(x: w * 0.2, y: w * 0.25))
                    path.addLine(to: CGPoint(x: w * 0.52, y: w * 0.18))
                    path.addLine(to: CGPoint(x: w * 0.78, y: w * 0.36))
                    path.addLine(to: CGPoint(x: w * 0.44, y: w * 0.45))
                }
                .stroke(Color.white.opacity(0.2), lineWidth: 0.8)

                Circle()
                    .fill(Color.white.opacity(0.5))
                    .frame(width: 3, height: 3)
                    .offset(x: w * 0.52, y: w * 0.18)
                Circle()
                    .fill(Color.white.opacity(0.4))
                    .frame(width: 2.5, height: 2.5)
                    .offset(x: w * 0.78, y: w * 0.36)
            } else {
                // Soft overlapping orb
                Circle()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: w * 0.55, height: w * 0.55)
                    .offset(x: w * 0.36, y: w * 0.52)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: max(11, w * 0.145), weight: .semibold, design: .serif))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                Rectangle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: max(14, w * 0.18), height: 1)

                Text(author)
                    .font(.system(size: max(8.5, w * 0.085), weight: .regular))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(max(8, w * 0.11))
        }
    }

    private func coverGradient(for title: String) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)],
            [Color(red: 0.22, green: 0.33, blue: 0.42), Color(red: 0.13, green: 0.21, blue: 0.29)],
            [Color(red: 0.65, green: 0.41, blue: 0.33), Color(red: 0.47, green: 0.28, blue: 0.22)],
            [Color(red: 0.20, green: 0.35, blue: 0.29), Color(red: 0.12, green: 0.23, blue: 0.19)],
            [Color(red: 0.31, green: 0.25, blue: 0.39), Color(red: 0.19, green: 0.14, blue: 0.25)]
        ]
        let hash = abs(title.hashValue)
        return palettes[hash % palettes.count]
    }
}
