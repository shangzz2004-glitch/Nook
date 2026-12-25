import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store
    var body: some View {
        TabView(selection: $store.settingsTab) {
            appearance.tabItem { Label("外观", systemImage: "paintpalette") }.tag(SettingsTab.appearance)
            workflow.tabItem { Label("使用习惯", systemImage: "keyboard") }.tag(SettingsTab.workflow)
            TagSettingsView(store: store).tabItem { Label("标签与缓存", systemImage: "tag") }.tag(SettingsTab.tagsAndCache)
            linkedFolders.tabItem { Label("关联目录", systemImage: "folder") }.tag(SettingsTab.linkedFolders)
        }
        .padding(18).frame(width: 500, height: 430)
        .background(ShelfTheme.canvas)
        .foregroundStyle(ShelfTheme.ink).tint(ShelfTheme.accent).preferredColorScheme(.light)
        .alert("提示", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("知道了") { store.alert = nil }
        } message: { Text(store.alert ?? "") }
    }
    private var appearance: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text("让 Nook 与你的桌面相配").font(.system(size: 19, weight: .medium, design: .serif))
                Text("外观实时生效，重启后也会保留。").font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("配色").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 12) {
                    ForEach(Palette.allCases, id: \.self) { palette in
                        Button { store.appearance.palette = palette } label: {
                            VStack(spacing: 7) {
                                Circle().fill(Color(hex: palette.accent)).frame(width: 28, height: 28)
                                    .overlay { if store.appearance.palette == palette { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) } }
                                Text(palette.name).font(.system(size: 11))
                            }.padding(10).frame(maxWidth: .infinity)
                                .background(store.appearance.palette == palette ? ShelfTheme.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).accessibilityLabel(palette.name)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("界面材质").font(.system(size: 12, weight: .semibold))
                Picker("界面材质", selection: $store.appearance.material) {
                    ForEach(InterfaceMaterial.allCases, id: \.self) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Text(GlassHost.nativeGlassAvailable ? "液态玻璃使用 Apple 原生动态玻璃效果。" : "此系统使用原生磨砂玻璃；macOS 26 及以上支持液态玻璃。")
                    .font(.system(size: 11)).foregroundStyle(ShelfTheme.muted)
            }
            Spacer(minLength: 0)
            Button("恢复默认外观") { store.appearance = AppearanceOptions() }.controlSize(.small)
        }.padding(18)
    }
    private var workflow: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            Text("随手呼出，接着工作").font(.system(size: 19, weight: .medium, design: .serif))
            Picker("全局快捷键", selection: $store.behavior.shortcut) {
                ForEach(HotkeyChoice.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.menu)
            Text("在任意应用中呼出 Nook；Nook 已激活时再次按下可收起。")
                .font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
            if let error = store.shortcutError { Text(error).font(.system(size: 11)).foregroundStyle(.orange) }
            Toggle("快捷键呼出时靠近鼠标", isOn: $store.behavior.nearCursor)
            Text("点击悬浮图标仍在图标位置展开；靠近屏幕边缘会自动避让。")
                .font(.system(size: 11)).foregroundStyle(ShelfTheme.muted)
            Divider()
            Text("最近新增：关联后新出现的文件，按发现时间排序。\n最近使用：在 Nook 中打开、预览或成功拖出的文件。")
                .font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
            Text("当前项目会自动监听文件变化；暂存篮只保存引用，不复制素材。")
                .font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
            Button("打开素材暂存篮") { store.onBasket?() }.controlSize(.small)
            Spacer(minLength: 0)
        }.padding(18)
        }
    }
    private var linkedFolders: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("管理关联文件夹").font(.system(size: 18, weight: .medium))
            Text("移除会清理这个项目的索引、收藏、标记和缓存，硬盘原件保留。").font(.system(size: 12)).foregroundStyle(ShelfTheme.muted)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(store.projects) { project in
                        HStack(spacing: 10) {
                            Image(systemName: "folder").foregroundStyle(ShelfTheme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(project.name).font(.system(size: 12, weight: .medium))
                                Text("\(store.connections.projects[project.id]?.title ?? "正在检查") · \(store.connections.projects[project.id]?.url?.path ?? project.originalPath)").font(.system(size: 10)).foregroundStyle(ShelfTheme.muted).lineLimit(1).truncationMode(.middle).help(project.originalPath)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Button("重新定位…") { store.relocateProject(project) }.controlSize(.small).disabled(store.moving)
                            Button("移除", role: .destructive) { store.remove(project) }.controlSize(.small).disabled(store.moving)
                                .accessibilityLabel("移除关联：\(project.name)")
                        }.padding(12).background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                if store.projects.isEmpty { Text("尚未关联文件夹").foregroundStyle(ShelfTheme.muted).padding(30) }
            }
            Button("关联文件夹…", systemImage: "plus") { store.addProject() }.controlSize(.small)
        }.padding(18)
    }
}
