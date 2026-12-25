import SwiftUI

struct TagSettingsView: View {
    @ObservedObject var store: Store
    @State private var editing: TagDefinition?
    @State private var delete: TagDefinition?
    @State private var isEditing = false
    @State private var name = ""
    @State private var color = TagColor.sage
    @State private var usage: Int64 = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("用途标签").font(.headline)
                    Spacer()
                    Button("新建标签…") { edit(nil) }
                }
                ForEach(store.tagCatalog.tags) { tag in
                    HStack {
                        Circle().fill(tag.color.tint).frame(width: 10, height: 10)
                        Text(tag.name).lineLimit(1)
                        Spacer()
                        Button("编辑") { edit(tag) }
                        Button("删除", role: .destructive) { delete = tag }
                    }
                }
                Divider()
                Text("离线缩略图").font(.headline)
                Text("已用 \(ByteCountFormatter.string(fromByteCount: usage, countStyle: .file))")
                Picker("缓存上限", selection: $store.cacheSettings.diskLimitBytes) {
                    ForEach(CacheSettings.choices, id: \.self) { limit in
                        Text(ByteCountFormatter.string(fromByteCount: limit, countStyle: .binary)).tag(limit)
                    }
                }
                Toggle("空闲时预热缩略图", isOn: $store.cacheSettings.prewarmEnabled)
                Button("清理缩略图缓存", role: .destructive) {
                    Task {
                        do {
                            try await store.clearThumbnailCache()
                            usage = await store.thumbnails.usage()
                        } catch { store.alert = error.localizedDescription }
                    }
                }
                Text("清理后需要在硬盘连接时重新生成离线预览。")
                    .font(.caption).foregroundStyle(ShelfTheme.muted)
            }.padding(18)
        }
        .task(id: store.cacheSettings.diskLimitBytes) { usage = await store.thumbnails.usage() }
        .sheet(isPresented: $isEditing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(editing == nil ? "新建用途标签" : "编辑用途标签").font(.headline)
                TextField("名称", text: $name)
                Picker("颜色", selection: $color) {
                    ForEach(TagColor.allCases, id: \.self) { value in
                        Label(value.title, systemImage: "circle.fill").foregroundStyle(value.tint).tag(value)
                    }
                }
                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { isEditing = false }
                    Button("保存") {
                        do { try store.saveTag(id: editing?.id, name: name, color: color); isEditing = false }
                        catch { store.alert = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 300)
        }
        .confirmationDialog("删除用途标签", isPresented: Binding(get: { delete != nil }, set: { if !$0 { delete = nil } }),
                            titleVisibility: .visible, presenting: delete) { tag in
            Button("删除“\(tag.name)”", role: .destructive) {
                do { try store.deleteTag(tag.id) }
                catch { store.alert = error.localizedDescription }
                delete = nil
            }
        } message: { tag in
            Text("将从 \(store.annotations.values.reduce(0) { count, entries in count + entries.values.filter { $0.tagIDs.contains(tag.id) }.count }) 项素材移除该标签，原文件保留。")
        }
    }

    private func edit(_ tag: TagDefinition?) {
        editing = tag
        name = tag?.name ?? ""
        color = tag?.color ?? .sage
        isEditing = true
    }
}
