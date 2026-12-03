#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

/// 站点封面：解密、带 Referer / UA 的抓取都交给解析层，界面只负责显示。
struct CatalogArtwork: View {
    let source: CatalogSource
    let urlString: String
    var aspect: Double = 2.0 / 3.0
    @State private var image: UIImage?
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.surface2)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.text4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .task(id: urlString) {
                image = await MobileArtworkCache.shared.image(for: source, urlString: urlString)
            }
    }
}

/// 普通外链图（直播频道 logo、正文配图）。
struct RemoteArtwork: View {
    let urlString: String
    var aspect: Double = 1
    @State private var image: UIImage?
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.surface2)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(theme.text4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .task(id: urlString) {
                image = await MobileArtworkCache.shared.image(forURL: urlString)
            }
    }
}
#endif