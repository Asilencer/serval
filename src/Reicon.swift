import AppKit
import SwiftUI

@MainActor
private enum ReiconImageCache {
    private static var images: [String: NSImage] = [:]

    static func image(named name: String) -> NSImage? {
        if let image = images[name] {
            return image
        }

        guard let url = Bundle.servalResources.url(
            forResource: name,
            withExtension: "svg"
        ), let image = NSImage(contentsOf: url) else {
            return nil
        }

        image.isTemplate = true
        images[name] = image
        return image
    }
}

@MainActor
struct Reicon: View {
    let name: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let image = ReiconImageCache.image(named: name) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "questionmark")
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
