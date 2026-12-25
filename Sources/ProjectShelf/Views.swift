import AppKit
import SwiftUI
import Quartz
import UniformTypeIdentifiers

@MainActor final class Preview: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = Preview()
    var item: NSURL?
    func show(_ url: URL) {
        item = url as NSURL
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.level = .floating
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { item == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { item }
}

struct AssetCard: View {
    @ObservedObject var store: Store
    let asset: Asset
    var full = true
    @State private var dropTargeted = false
    @State private var hovered = false
    var body: some View {
        card.background(FileItemMarker(path: asset.path))
        // Ordinary file cards receive into the current folder; only directory cards redirect the drop.
        .onDrop(of: [UTType.fileURL], delegate: FileDrop(store: store, folder: asset.isDirectory ? asset.path : nil, targeted: $dropTargeted))
        .onTapGesture(count: 2) {
            if asset.isDirectory { store.openFolder(asset.path) }
            else { store.openAsset(asset) }
        }
        .onHover { hovered = $0 }
        .overlay(alignment: .topTrailing) {
            if hovered && store.display.mode != "列表", store.url(for: asset) != nil {
                Button { store.previewAsset(asset) } label: {
                    Image(systemName: "eye").font(.system(size: 11)).padding(5)
                        .background(.regularMaterial, in: Circle())
                }.buttonStyle(.plain).help("快速预览（空格）").padding(3)
            }
        }
        .contextMenu {
            if asset.isDirectory {
                Button("打开文件夹", systemImage: "folder") { store.openFolder(asset.path) }
                Button(store.isFavorite(asset.path) ? "取消收藏目录" : "收藏目录", systemImage: "star") { store.toggleFavorite(asset.path) }
            }
            Button("快速预览", systemImage: "eye") { store.previewAsset(asset) }.disabled(store.root == nil)
            Button("用默认软件打开", systemImage: "arrow.up.forward.app") { store.openAsset(asset) }.disabled(store.root == nil)
            let files = store.annotationTargets(fallback: asset)
            if !files.isEmpty {
                let state = store.markState(files, matching: \.starred)
                Button(state == .present ? "取消星标（\(files.count)）" : "添加星标（\(files.count)）", systemImage: "star") { store.toggleStar(files) }
                Menu("用途标签（\(files.count)）") { TagActions(store: store, files: files) }
            }
            Button("加入暂存篮", systemImage: "tray.and.arrow.down") { store.collectSelection(fallback: asset) }.disabled(store.root == nil)
            if store.selection.count > 1 {
                Button("移动已选 \(store.selection.count) 项到…", systemImage: "folder") { store.moveSelected() }.disabled(store.root == nil || store.moving)
            }
            Button("重命名…", systemImage: "pencil") { store.renameAsset(asset) }.disabled(store.root == nil || store.moving || (store.selection.contains(asset.path) && store.selection.count > 1))
            Button("在访达中显示", systemImage: "folder") { if let url = store.url(for: asset) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }.disabled(store.root == nil)
            Button("复制文件路径", systemImage: "doc.on.doc") {
                guard let url = store.url(for: asset) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }.disabled(store.root == nil)
        }
        .help(detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(asset.name)，\(asset.kind)")
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(store.selection.contains(asset.path) ? "已选" : "未选")
        .accessibilityAction { store.select(asset.path) }
    }
    var card: some View {
        Group {
            if store.display.mode == "列表" { row }
            else if store.display.mode == "文件图标" { iconTile }
            else { tile }
        }
        .padding(.horizontal, store.display.mode == "列表" ? 6 : 8)
        .padding(.vertical, store.display.mode == "列表" ? 2 : 8)
        .background(store.selection.contains(asset.path) ? ShelfTheme.sage : (store.display.mode != "缩略图" ? (hovered ? ShelfTheme.hover : Color.clear) : ShelfTheme.surface), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(store.selection.contains(asset.path) ? ShelfTheme.accent.opacity(0.45) : (store.display.mode != "缩略图" ? Color.clear : ShelfTheme.line.opacity(0.75)), lineWidth: 0.7))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(dropTargeted ? ShelfTheme.accent : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
    private var annotation: AssetAnnotation { store.currentAnnotations[asset.path] ?? AssetAnnotation() }
    private var tags: [TagDefinition] { store.tagCatalog.tags.filter { annotation.tagIDs.contains($0.id) } }
    private var media: MediaRecord? { store.currentMedia[asset.path] }
    private var detail: String {
        [asset.path, media?.displayDimensions, media?.displayDuration,
         annotation.starred ? "已星标" : nil, tags.isEmpty ? nil : tags.map(\.name).joined(separator: "、")]
            .compactMap { $0 }.joined(separator: "\n")
    }
    private func thumbnail(iconsOnly: Bool = false, compact: Bool = false) -> some View {
        ThumbnailView(service: store.thumbnails, key: ThumbnailKey(project: store.selected, path: asset.path, fingerprint: FileFingerprint(asset)),
                      url: store.url(for: asset), asset: asset, iconsOnly: iconsOnly, compact: compact)
            .id(store.thumbnailRevision)
    }
    private var row: some View {
        HStack(spacing: 7) {
            thumbnail(iconsOnly: !store.display.previews, compact: true)
                .frame(width: store.display.previews ? 24 : 18, height: store.display.previews ? 24 : 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(asset.name).font(.system(size: 11, weight: .medium)).foregroundStyle(ShelfTheme.ink).lineLimit(1)
                    AssetBadges(annotation: annotation, tags: tags, limit: full ? 2 : 1)
                }
                if (asset.path as NSString).deletingLastPathComponent != "" {
                    Text((asset.path as NSString).deletingLastPathComponent).font(.system(size: 9)).foregroundStyle(ShelfTheme.muted).lineLimit(1).truncationMode(.middle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if full {
                if let attribute = media?.displayDuration ?? media?.displayDimensions { Text(attribute).lineLimit(1) }
                Text(asset.modified, format: .dateTime.year().month().day().hour().minute()).frame(width: 140, alignment: .trailing)
            }
            Text(asset.isDirectory ? "文件夹" : ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)).frame(width: 65, alignment: .trailing)
        }.font(.system(size: 10)).foregroundStyle(ShelfTheme.muted)
    }
    private var iconTile: some View {
        VStack(spacing: 5) {
            thumbnail(iconsOnly: !store.display.previews, compact: true)
                .frame(width: store.iconSize, height: store.iconSize)
                .overlay(alignment: .topLeading) { AssetBadges(annotation: annotation, tags: tags, limit: 1) }
            Text(asset.name)
                .font(.system(size: 11, weight: .medium)).foregroundStyle(ShelfTheme.ink)
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }.frame(maxWidth: .infinity)
    }
    private var tile: some View {
        VStack(alignment: .leading, spacing: 7) {
            thumbnail().frame(height: store.tileHeight)
                .frame(maxWidth: .infinity)
                .background(ShelfTheme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topLeading) { AssetBadges(annotation: annotation, tags: tags).padding(4) }
                .overlay(alignment: .bottomTrailing) {
                    if store.root != nil, let value = media?.displayDuration ?? media?.resolution?.title {
                        Text(value).font(.system(size: 9)).padding(3).background(.regularMaterial, in: Capsule()).padding(3)
                    }
                }
            Text(asset.name).font(.system(size: 11, weight: .medium)).foregroundStyle(ShelfTheme.ink).lineLimit(1)

        }
    }
}

struct MainView: View {
    @ObservedObject var store: Store
    private var selection: String? {
        store.keyboardFocusPath.flatMap { store.selection.contains($0) ? $0 : nil }
            ?? store.selectionAnchor.flatMap { store.selection.contains($0) ? $0 : nil }
            ?? store.selection.first
    }
    @FocusState private var searchFocused: Bool
    @FocusState private var browserFocused: Bool
    @State private var dropTargeted = false
    @State private var basketDropTargeted = false
    @State private var width: CGFloat = 820
    @State private var filterPresented = false
    @State private var tagsPresented = false
    private var layout: BrowserLayout { BrowserLayout(width: width, compact: store.compact) }
    private var columns: Int { store.display.mode == "列表" ? 1 : layout.columns(tileWidth: store.tileWidth) }
    var body: some View {
        GeometryReader { proxy in
            browser.onChange(of: proxy.size.width, initial: true) { _, value in width = value }
        }
    }

    private var browser: some View {
        VStack(spacing: 0) {
            header.fixedSize(horizontal: false, vertical: true)
            Divider().overlay(ShelfTheme.line)
            HStack(spacing: 0) {
                if layout.hasSidebar { sidebar.frame(width: 180); Divider().overlay(ShelfTheme.line) }
                content
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            .clipped()
            Divider().overlay(ShelfTheme.line)
            footer.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
        .frame(minWidth: 0, minHeight: 0)
        .background(ShelfTheme.canvas)
        .tint(ShelfTheme.accent)
        .foregroundStyle(ShelfTheme.ink)
        .preferredColorScheme(.light)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL], delegate: FileDrop(store: store, targeted: $dropTargeted))
        .controlSize(.small)
        .alert("提示", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("知道了") { store.alert = nil }
        } message: { Text(store.alert ?? "") }
        .background {
            Button("搜索素材") { searchFocused = true }
                .keyboardShortcut("f").hidden().frame(width: 0, height: 0)
            Button("返回上层") { store.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command).hidden().frame(width: 0, height: 0)
            Button("新建文件夹") { store.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift]).hidden().frame(width: 0, height: 0)
        }
        .onChange(of: store.selected) { _, _ in store.selection = [] }
        .onChange(of: store.query) { _, _ in store.selection = [] }
        .onChange(of: store.filter) { _, _ in store.selection = [] }
        .onChange(of: store.folder) { _, _ in store.selection = [] }
        .onChange(of: store.allFiles) { _, _ in store.selection = [] }
        .onChange(of: store.selection) { _, value in if !value.isEmpty { browserFocused = true } }
        .onKeyPress(keys: [.downArrow, .upArrow, .rightArrow, .leftArrow]) { press in
            let horizontal = press.key == .leftArrow ? -1 : press.key == .rightArrow ? 1 : 0
            let vertical = press.key == .upArrow ? -1 : press.key == .downArrow ? 1 : 0
            if press.modifiers.contains(.command) { return .ignored }
            return moveSelection(horizontal: horizontal, vertical: vertical, extend: press.modifiers.contains(.shift))
        }
        .onKeyPress(keys: ["s", "t", "f"]) { press in
            guard browserFocused, !searchFocused, !store.moving,
                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                  press.modifiers == [.command, .shift] else { return .ignored }
            switch press.key {
            case "s": store.toggleStar(store.annotationTargets())
            case "t": tagsPresented = true
            case "f": filterPresented = true
            default: return .ignored
            }
            return .handled
        }
        .onKeyPress(.return) {
            guard browserFocused, store.selection.count == 1, !store.moving, let asset = selectedAsset else { return .ignored }
            store.renameAsset(asset)
            return .handled
        }
        .onKeyPress(.escape) {
            guard browserFocused else { return .ignored }
            store.selection = []; return .handled
        }
        .onKeyPress(.space) {
            guard browserFocused, let asset = selectedAsset, store.url(for: asset) != nil else { return .ignored }
            store.previewAsset(asset)
            return .handled
        }
    }
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Nook").font(.system(size: store.compact ? 16 : 19, weight: .medium, design: .serif))

            }.foregroundStyle(ShelfTheme.accent).fixedSize(horizontal: true, vertical: true)
                .onTapGesture(count: 2) { store.onCollapse?() }
            Divider().frame(height: 22).overlay(ShelfTheme.line)
                Menu {
                    ForEach(store.projects) { project in
                        Button { store.selected = project.id } label: {
                            if store.selected == project.id { Label(project.name, systemImage: "checkmark") }
                            else { Text(project.name) }
                        }
                    }
                    if !store.projects.isEmpty { Divider() }
                    Button("关联项目文件夹…", systemImage: "folder.badge.plus") { store.addProject() }
                    Button("管理关联文件夹…", systemImage: "folder.badge.gearshape") { store.showSettings(tab: .linkedFolders) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(ShelfTheme.muted)
                        Text(store.current?.name ?? "选择项目").font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 24)
                }
                .menuStyle(.borderlessButton)
                .disabled(store.moving)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusEffectDisabled()
                .accessibilityLabel("选择项目")
                .help(store.current?.name ?? "选择或关联项目文件夹")
                .layoutPriority(1)
            HStack(spacing: 4) {
            Button { store.floating.toggle() } label: {
                Image(systemName: store.floating ? "pin.fill" : "pin").frame(width: 24, height: 24)
                    .foregroundStyle(store.floating ? ShelfTheme.accent : ShelfTheme.muted)
                    .background(store.floating ? ShelfTheme.sage : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            }
                .help(store.floating ? "取消始终置顶" : "始终置顶").accessibilityLabel(store.floating ? "取消置顶" : "始终置顶")
            Button { store.compact.toggle() } label: { Image(systemName: store.compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left").frame(width: 24, height: 24) }
                .help(store.compact ? "展开窗口" : "切换悬浮小窗").accessibilityLabel(store.compact ? "展开窗口" : "悬浮小窗")
            Button { store.onCollapse?() } label: { Image(systemName: "minus").frame(width: 22, height: 24) }
                .help("收起为悬浮图标").accessibilityLabel("收起为悬浮图标")
            if !layout.narrow {
                Button { store.showSettings() } label: { Image(systemName: "gearshape").frame(width: 22, height: 24) }
                    .help("设置").accessibilityLabel("设置")
                Divider().frame(height: 16).padding(.horizontal, 3)
            }
            Menu {
                if layout.narrow { Button("设置…", systemImage: "gearshape") { store.showSettings() } }
                Button("新建文件夹…", systemImage: "folder.badge.plus") { store.newFolder() }
                    .disabled(store.dropDestination() == nil || store.moving)
                Button("关联项目文件夹…", systemImage: "link") { store.addProject() }
                Button("管理关联文件夹…", systemImage: "folder.badge.gearshape") { store.showSettings(tab: .linkedFolders) }
            } label: { Image(systemName: layout.narrow ? "ellipsis.circle" : "plus").frame(width: 20, height: 24) }
                .menuStyle(.borderlessButton).fixedSize().help("新建文件夹或关联项目").accessibilityLabel("添加文件夹")
            }.font(.system(size: 11)).fixedSize()
        }.buttonStyle(ShelfToolStyle()).padding(.horizontal, 12).padding(.vertical, 9).background(ShelfTheme.sidebar.opacity(0.65))
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("项目收藏").font(.system(size: 11, weight: .semibold)).foregroundStyle(ShelfTheme.muted); Spacer(); Text("\(store.projects.count)").font(.caption).foregroundStyle(ShelfTheme.muted) }
                .padding(.horizontal, 14).padding(.top, 18)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(store.projects) { project in
                        Button { store.selected = project.id } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "folder.fill").foregroundStyle(store.selected == project.id ? ShelfTheme.accent : Color.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(project.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text(store.isOnline(project) ? "已连接" : "离线").font(.system(size: 10)).foregroundStyle(ShelfTheme.muted)
                                }
                                Spacer(minLength: 0)
                                Circle().fill(store.isOnline(project) ? Color.green : Color.gray.opacity(0.5)).frame(width: 6, height: 6)
                            }.padding(10).contentShape(Rectangle())
                                .background(store.selected == project.id ? ShelfTheme.sage : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                        .disabled(store.moving)
                        .contextMenu {
                            Button("重新定位文件夹…") { store.relocateProject(project) }.disabled(store.moving)
                            Button("修改项目名称") { store.renameProject(project) }
                            Button("移除项目关联（保留原文件）") { store.remove(project) }.disabled(store.moving)
                        }
                    }
                }.padding(.horizontal, 8)
            }
            Button { store.addProject() } label: { Label("关联项目文件夹", systemImage: "plus") .frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).padding(.horizontal, 12)
            Button("管理关联目录", systemImage: "folder.badge.gearshape") { store.showSettings(tab: .linkedFolders) }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(ShelfTheme.accent).padding(.horizontal, 15)
            Text("本地目录 · 随手取用") .font(.system(size: 10)).foregroundStyle(ShelfTheme.muted).padding(.horizontal, 15).padding(.bottom, 14)
        }.background(ShelfTheme.sidebar)
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 9) {
            if store.current != nil {
                folderNavigation
                if store.root == nil {
                    HStack {
                        Label(store.scanning ? "正在检查目录" : "硬盘离线", systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.orange).lineLimit(1)
                        Spacer(minLength: 0)
                        if let project = store.current {
                            Button("重新定位…") { store.relocateProject(project) }.disabled(store.moving)
                        }
                    }.font(.system(size: 11))
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(ShelfTheme.muted)
                    TextField(store.allFiles || store.activityFilter != .all ? "搜索整个项目…" : "搜索当前文件夹及子文件夹…", text: $store.query).textFieldStyle(.plain).focused($searchFocused)
                    if !store.query.isEmpty { Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(ShelfTheme.muted) }
                }.padding(.horizontal, 10).padding(.vertical, 8)
                    .background(ShelfTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(searchFocused ? ShelfTheme.accent.opacity(0.6) : ShelfTheme.line, lineWidth: 0.7))
                displayControls
                if store.filterCount > 0 {
                    HStack {
                        Button {
                            filterPresented = true
                        } label: {
                            Text(layout.full ? store.filterLabels.prefix(3).joined(separator: " · ") + (store.filterCount > 3 ? " +\(store.filterCount - 3)" : "") : "筛选 \(store.filterCount)")
                                .lineLimit(1)
                        }.buttonStyle(.link)
                        Spacer(minLength: 0)
                        Button("清除") { store.clearFilters() }.buttonStyle(.link)
                    }.font(.system(size: 10))
                }
                if store.visible.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: store.scanning ? "hourglass" : "tray").font(.system(size: 34, weight: .light)).foregroundStyle(ShelfTheme.muted)
                        Text(store.scanning ? "正在读取素材…" : store.mediaAnalyzing && store.assetFilters.hasMedia ? "正在分析媒体属性…" : store.query.isEmpty && store.filterCount == 0 ? (store.activityFilter == .all ? "此文件夹为空" : "暂无\(store.activityFilter.rawValue)记录") : "没有匹配的素材").font(.system(size: 13)).foregroundStyle(ShelfTheme.muted)
                        if !store.scanning && (!store.query.isEmpty || store.filterCount > 0) {
                            Button("清除搜索和筛选") { store.query = ""; store.clearFilters() }
                                .buttonStyle(.bordered)
                        }
                    }.frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                    ScrollView {
                        if store.display.mode == "列表" {
                            LazyVStack(spacing: 0) {
                                ForEach(store.visible) { asset in AssetCard(store: store, asset: asset, full: layout.full).id(asset.path) }
                            }.padding(2)
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: columns), spacing: 10) {
                                ForEach(store.visible) { asset in AssetCard(store: store, asset: asset, full: layout.full).id(asset.path) }
                            }.padding(2)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onDrop(of: [UTType.fileURL], delegate: FileDrop(store: store, targeted: $dropTargeted))
                    .focusable().focusEffectDisabled().focused($browserFocused)
                    .overlay(BrowserInput(store: store).allowsHitTesting(false))
                    .onChange(of: store.keyboardFocusPath) { _, value in
                        if let value { proxy.scrollTo(value) }
                    }
                    }
                }
            } else {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "externaldrive.badge.plus").font(.system(size: 32, weight: .ultraLight)).foregroundStyle(ShelfTheme.accent)
                    Text("把项目放到手边").font(.system(size: 18, weight: .semibold))
                    Text("关联电脑或移动硬盘上的项目文件夹\n集中浏览所有子文件夹里的素材").multilineTextAlignment(.center).foregroundStyle(ShelfTheme.muted).font(.system(size: 13))
                    Button("关联第一个项目") { store.addProject() }.buttonStyle(.borderedProminent).controlSize(.small)
                    Text("关联文件夹不复制素材，拖入会移动原文件") .font(.system(size: 11)).foregroundStyle(ShelfTheme.muted)
                }.frame(maxWidth: .infinity)
                Spacer()
            }
        }.padding(layout.padding).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShelfTheme.canvas)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL], delegate: FileDrop(store: store, targeted: $dropTargeted))
        .overlay(alignment: .bottom) {
            if dropTargeted && !basketDropTargeted {
                Label("移动到此文件夹", systemImage: "folder.badge.plus")
                    .font(.system(size: 12, weight: .medium)).padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(10)
                    .allowsHitTesting(false)
            }
        }
        .overlay(Rectangle().stroke(dropTargeted ? ShelfTheme.accent : .clear, lineWidth: 2).allowsHitTesting(false))
    }
    private var folderNavigation: some View {
        HStack(spacing: 7) {
            Button { store.goUp() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).disabled(store.folder.isEmpty || store.allFiles)
                .help("返回上层（⌘↑）").accessibilityLabel("返回上层文件夹")
            Menu {
                Button(store.current?.name ?? "项目根目录") { store.openFolder("") }
                Divider()
                Button("最近新增（整个项目）", systemImage: "sparkles") { store.activityFilter = .added }
                Button("最近使用（整个项目）", systemImage: "clock") { store.activityFilter = .used }
                Divider()
                ForEach(folderAncestors, id: \.self) { path in
                    Button(path) { store.openFolder(path) }
                }
            } label: {
                Text(store.activityFilter != .all ? store.activityFilter.rawValue : (store.allFiles ? "整个项目" : (store.folder.isEmpty ? (store.current?.name ?? "项目") : (store.folder as NSString).lastPathComponent)))
                    .lineLimit(1).truncationMode(.middle)
            }.menuStyle(.borderlessButton).frame(maxWidth: .infinity, alignment: .leading)
                .help(store.folder.isEmpty ? "项目根目录" : store.folder).accessibilityLabel("文件夹路径导航")
            if !store.allFiles && store.activityFilter == .all {
                Button { store.toggleFavorite(store.folder) } label: { Image(systemName: store.isFavorite(store.folder) ? "star.fill" : "star") }
                    .buttonStyle(.plain).help("收藏当前目录").accessibilityLabel("收藏当前目录")
            }
            Menu {
                if store.currentFavorites.isEmpty { Text("暂无收藏目录") }
                ForEach(store.currentFavorites) { item in
                    Button(item.path.isEmpty ? "项目根目录" : item.path) { store.openFolder(item.path) }
                }
            } label: { Image(systemName: "star.circle") }.menuStyle(.borderlessButton).fixedSize().help("收藏目录").accessibilityLabel("收藏目录")
            if store.activityFilter != .all {
                Button("返回目录") { store.activityFilter = .all }.buttonStyle(.plain).foregroundStyle(ShelfTheme.accent)
            } else if layout.narrow {
                Menu {
                    Button("当前文件夹") { store.allFiles = false }
                    Button("全部素材") { store.allFiles = true }
                } label: { Image(systemName: store.allFiles ? "square.stack" : "folder") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("浏览范围")
            } else {
            ShelfSegments(selection: $store.allFiles, options: [(false, "文件夹", nil), (true, "全部", nil)])
                .frame(width: 108).accessibilityLabel("浏览范围")
            }
        }.font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
    }
    private var folderAncestors: [String] {
        let parts = store.folder.split(separator: "/")
        return parts.indices.map { parts[...$0].joined(separator: "/") }
    }
    private var displayControls: some View {
        HStack(spacing: layout.narrow ? 6 : 8) {
            ShelfSegments(selection: $store.display.mode, options: [("缩略图", "缩略图", "photo.on.rectangle.angled"), ("文件图标", "文件图标", "square.grid.2x2"), ("列表", "列表", "list.bullet")])
                .frame(width: layout.narrow ? 96 : 102).accessibilityLabel("显示方式")
            Button { filterPresented.toggle() } label: {
                Image(systemName: store.filterCount == 0 ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }.buttonStyle(.plain).accessibilityLabel("筛选素材").help("筛选（⌘⇧F）")
                .popover(isPresented: $filterPresented) { FilterPopover(store: store) }
                .popover(isPresented: $tagsPresented) {
                    VStack(alignment: .leading) {
                        Menu("标签（\(store.annotationTargets().count) 项）") {
                            TagActions(store: store, files: store.annotationTargets())
                        }
                    }.padding(12)
                }
            Menu {
                ForEach(ActivityFilter.allCases, id: \.self) { choice in
                    Button(choice.rawValue) { store.activityFilter = choice }
                }
            } label: { Image(systemName: store.activityFilter == .all ? "clock" : "clock.fill") }
                .menuStyle(.borderlessButton).fixedSize().help("最近新增与最近使用").accessibilityLabel("最近素材")
            Spacer(minLength: 0)
            Button { store.undoLastOperation() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.plain).disabled(store.undoHistory.isEmpty || store.moving)
                .help("撤销：\(store.undoHistory.last?.name ?? "无操作")（⌘Z）").accessibilityLabel("撤销文件操作")
            if layout.full {
                Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(store.scanning || store.moving).accessibilityLabel("刷新项目")
            }
            Menu {
                if !layout.full { Button("刷新项目", systemImage: "arrow.clockwise") { store.refresh() }.disabled(store.scanning || store.moving) }
                Toggle("显示内容预览", isOn: $store.display.previews).disabled(store.display.mode == "缩略图")
                Picker("图标大小", selection: $store.display.size) {
                    ForEach(["小", "中", "大"], id: \.self) { Text($0).tag($0) }
                }.disabled(store.display.mode == "列表")
                Picker("排序依据", selection: $store.display.sort) {
                    ForEach(["名称", "类型", "修改时间", "大小"], id: \.self) { Text($0).tag($0) }
                }
                Picker("排列方向", selection: $store.display.descending) {
                    Text("升序").tag(false)
                    Text("降序").tag(true)
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("显示与排序")
        }.font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
    }

    private var selectedAsset: Asset? { selection.flatMap { store.assetsByPath[$0] } }
    private func moveSelection(horizontal: Int, vertical: Int, extend: Bool) -> KeyPress.Result {
        guard browserFocused, !searchFocused, !store.moving else { return .ignored }
        let files = store.visible
        let index = selection.flatMap { store.browser.visibleIndexByPath[$0] }
        guard let next = BrowserLayout.nextIndex(index, count: files.count, columns: columns, horizontal: horizontal, vertical: vertical) else { return .ignored }
        let path = files[next].path
        store.select(path, modifiers: extend ? .shift : [])
        store.keyboardFocusPath = path
        return .handled
    }
    private var footer: some View {
        HStack(spacing: 7) {
            if store.scanning || store.moving { ProgressView().controlSize(.mini) }
            if store.current != nil {
                Circle().fill(store.root == nil ? Color.orange : ShelfTheme.accent).frame(width: 5, height: 5)
                    .help(store.root == nil ? "硬盘离线，连接后自动恢复" : "项目已连接")
                Text("\(store.visible.count) 项").fixedSize()
                if store.selection.count > 1 {
                    Text("已选 \(store.selection.count) 项").foregroundStyle(ShelfTheme.accent)
                } else if let asset = selectedAsset, !layout.narrow {
                    Text("·").foregroundStyle(ShelfTheme.muted)
                    Text(asset.name).lineLimit(1).truncationMode(.middle).help(asset.path)
                } else if !layout.narrow {
                    Text(store.moving ? "正在移动文件…" : (store.root == nil ? "等待硬盘连接" : (store.allFiles || store.activityFilter != .all ? "切到文件夹可拖入" : "拖入即移动"))).foregroundStyle(ShelfTheme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let asset = selectedAsset, let url = store.url(for: asset) {
                    if !asset.isDirectory {
                    Button { store.previewAsset(asset) } label: { Image(systemName: "eye") }
                        .help("快速预览（空格）").accessibilityLabel("快速预览选中素材")
                    }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }
                        .help("在访达中显示").accessibilityLabel("在访达中显示选中素材")
                } else if let project = store.current {
                    Button {
                        if let root = store.root { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                    } label: { Image(systemName: "folder") }
                        .disabled(store.root == nil)
                        .help(store.root?.path ?? project.originalPath).accessibilityLabel("在访达中显示项目")
                }
            } else {
                Text("关联文件夹，开始整理项目").foregroundStyle(ShelfTheme.muted)
                Spacer()
            }
            Button { store.onBasket?() } label: { Label("\(store.basket.count)", systemImage: "tray") }
                .help("素材暂存篮：拖入只收集引用，不移动原文件").accessibilityLabel("素材暂存篮")
                .padding(.horizontal, 5).background(basketDropTargeted ? ShelfTheme.sage : .clear, in: RoundedRectangle(cornerRadius: 5))
                .onDrop(of: [UTType.fileURL], isTargeted: $basketDropTargeted) { providers in
                    store.collectDrop(providers); store.onBasket?(); return true
                }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 10)).foregroundStyle(ShelfTheme.muted)
        .padding(.horizontal, 12).frame(height: 28).background(ShelfTheme.sidebar.opacity(0.6)).help(store.message)
    }
}
