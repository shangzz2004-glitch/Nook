import AppKit
import SwiftUI

struct ThumbnailView: View {
    let service: ThumbnailService
    let key: ThumbnailKey
    let url: URL?
    let asset: Asset
    var iconsOnly = false
    var compact = false
    @State private var image: CGImage?

    private struct RequestID: Hashable {
        let key: ThumbnailKey
        let url: URL?
        let iconsOnly: Bool
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else if asset.isDirectory {
                    Image(systemName: "folder").resizable().scaledToFit().padding(3).foregroundStyle(ShelfTheme.accent)
                } else {
                    Image(systemName: asset.symbol).resizable().scaledToFit().padding(4).foregroundStyle(ShelfTheme.muted)
                }
            }.padding(compact ? 2 : 6).frame(maxWidth: .infinity, maxHeight: .infinity)
            if url == nil && !asset.isDirectory {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: compact ? 8 : 10)).padding(2)
                    .foregroundStyle(ShelfTheme.ink).background(.regularMaterial, in: Capsule())
                    .help("原文件离线").accessibilityLabel("原文件离线")
            }
        }
        .task(id: RequestID(key: key, url: url, iconsOnly: iconsOnly)) {
            if iconsOnly || asset.isDirectory { image = nil; return }
            let result = await service.image(key: key, url: url, kind: asset.kind)
            if !Task.isCancelled { image = result }
        }
    }
}
