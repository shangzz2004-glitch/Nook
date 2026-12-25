import SwiftUI
import UniformTypeIdentifiers

struct BasketView: View {
    @ObservedObject var store: Store
    @State private var targeted = false
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("素材暂存篮").font(.system(size: 20, weight: .medium, design: .serif))
                    Text("收集引用，原文件留在原处。").font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
                }
                Spacer()
                Button("清空") { store.removeBasket(Set(store.basket.map { $0.id.uuidString })) }.disabled(store.basket.isEmpty)
            }
            if store.basket.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 32, weight: .light))
                    Text("把不同文件夹的素材放到一起").font(.system(size: 14))
                    Text("拖入文件，或在项目中右键选择“加入暂存篮”。")
                        .font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(ShelfTheme.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(store.basket) { item in
                            row(item).background(FileItemMarker(path: item.id.uuidString))
                        }
                    }.padding(2)
                }
                .overlay(BrowserInput(store: store, basket: true).allowsHitTesting(false))
                .focusable().focusEffectDisabled().focused($focused)
                .onChange(of: store.basketSelection) { _, selection in if !selection.isEmpty { focused = true } }
                .onKeyPress(.space) {
                    guard let item = store.basket.first(where: { store.basketSelection.contains($0.id.uuidString) }) else { return .ignored }
                    store.previewReference(item); return .handled
                }
                .onKeyPress(.escape) { store.basketSelection = []; return .handled }
            }
            Divider()
            Text(store.basketDragStatus ?? (store.basketSelection.isEmpty ? "\(store.basket.count) 项 · ⌘多选后拖动，可批量拖出" : "已选 \(store.basketSelection.count) 项 · 拖动任意选中项即可批量拖出"))
                .font(.system(size: 11)).foregroundStyle(ShelfTheme.muted)
            Text("移除或清空只移除引用；拖出后的复制／移动由接收应用决定。")
                .font(.system(size: 10)).foregroundStyle(ShelfTheme.muted)
        }
        .padding(18).frame(minWidth: 360, minHeight: 320)
        .background(ShelfTheme.canvas).foregroundStyle(ShelfTheme.ink).tint(ShelfTheme.accent).preferredColorScheme(.light)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(targeted ? ShelfTheme.accent : .clear, lineWidth: 2))
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in store.collectDrop(providers); return true }
        .alert("提示", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("知道了") { store.alert = nil }
        } message: { Text(store.alert ?? "") }
    }
    private func row(_ item: FileReference) -> some View {
        let url = store.connections.references[item.id]?.url
        let selected = store.basketSelection.contains(item.id.uuidString)
        return HStack(spacing: 10) {
            Group {
                if let (key, asset, url) = store.thumbnailRequest(item) {
                    ThumbnailView(service: store.thumbnails, key: key, url: url, asset: asset, compact: true)
                        .id(store.thumbnailRevision)
                } else {
                    Image(systemName: "doc.badge.ellipsis").foregroundStyle(ShelfTheme.muted)
                }
            }.frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(url?.lastPathComponent ?? item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(url == nil ? "离线或原文件不可用" : (url?.deletingLastPathComponent().path ?? item.originalPath))
                    .font(.system(size: 10)).foregroundStyle(url == nil ? Color.orange : ShelfTheme.muted).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { store.previewReference(item) } label: { Image(systemName: "eye") }.buttonStyle(.plain).disabled(url == nil).help("快速预览")
            Button { store.removeBasket([item.id.uuidString]) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("移除引用，保留原文件")
        }
        .padding(10).background(selected ? ShelfTheme.sage : ShelfTheme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? ShelfTheme.accent.opacity(0.4) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.openReference(item) }
        .contextMenu {
            Button("打开") { store.openReference(item) }.disabled(url == nil)
            Button("快速预览") { store.previewReference(item) }.disabled(url == nil)
            Button("在访达中显示") { store.showReferenceInFinder(item) }.disabled(url == nil)
            Button("移除引用（保留原文件）") { store.removeBasket([item.id.uuidString]) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name).accessibilityValue(selected ? "已选" : "未选")
    }
}
