import SwiftUI

struct FilterPopover: View {
    @ObservedObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("筛选素材").font(.headline)
                    Spacer()
                    Button("清除") { store.clearFilters() }.buttonStyle(.link)
                }
                Toggle("仅星标", isOn: $store.assetFilters.starredOnly)
                Picker("文件类型", selection: $store.filter) {
                    ForEach(["全部", "图片", "视频", "音频", "其他"], id: \.self) { Text($0).tag($0) }
                }
                if !store.tagCatalog.tags.isEmpty {
                    Text("用途标签").font(.subheadline.weight(.medium))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                        ForEach(store.tagCatalog.tags) { tag in
                            Toggle(tag.name, isOn: Binding(get: { store.assetFilters.tagIDs.contains(tag.id) }, set: { enabled in
                                if enabled { store.assetFilters.tagIDs.insert(tag.id) }
                                else { store.assetFilters.tagIDs.remove(tag.id) }
                            }))
                        }
                    }
                }
                Picker("方向", selection: $store.assetFilters.orientation) {
                    Text("不限").tag(nil as MediaOrientation?)
                    ForEach(MediaOrientation.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                Picker("分辨率", selection: $store.assetFilters.resolution) {
                    Text("不限").tag(nil as ResolutionTier?)
                    ForEach(ResolutionTier.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                Picker("时长", selection: $store.assetFilters.duration) {
                    Text("不限").tag(nil as DurationTier?)
                    ForEach(DurationTier.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                Button("管理标签…") { store.showSettings(tab: .tagsAndCache) }.buttonStyle(.link)
            }.padding(15)
        }.frame(idealHeight: 360, maxHeight: 380).frame(width: 288)
    }
}

extension Store {
    func clearFilters() { filter = "全部"; assetFilters = AssetFilters() }
    var filterCount: Int { assetFilters.count + (filter == "全部" ? 0 : 1) }
    var filterLabels: [String] {
        var titles: [String] = []
        if filter != "全部" { titles.append(filter) }
        if assetFilters.starredOnly { titles.append("已星标") }
        if !assetFilters.tagIDs.isEmpty {
            titles.append(tagCatalog.tags.filter { assetFilters.tagIDs.contains($0.id) }.map(\.name).joined(separator: "、"))
        }
        if let value = assetFilters.orientation { titles.append(value.title) }
        if let value = assetFilters.resolution { titles.append(value.title) }
        if let value = assetFilters.duration { titles.append(value.title) }
        return titles
    }
}
