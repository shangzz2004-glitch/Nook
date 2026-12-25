#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source ./release-version.sh
nook_read_version
RELEASE_DIR="${NOOK_RELEASE_DIR:-$PWD/dist}"
OUTPUT="$RELEASE_DIR/Nook-$NOOK_VERSION-macOS-通用版.dmg"
if [[ -e "$OUTPUT" || -L "$OUTPUT" || -e "$OUTPUT.sha256" || -L "$OUTPUT.sha256" ]]; then
    print -u2 "Release image or checksum already exists at $OUTPUT"
    exit 1
fi
WORK="$(mktemp -d -t nook-dmg)"
MOUNT="$WORK/mount"
cleanup() {
    if [[ -f "$WORK/attached" ]]; then
        hdiutil detach "$MOUNT" || hdiutil detach -force "$MOUNT" || return 1
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT
STAGING="$WORK/image"
mkdir -p "$STAGING" "$MOUNT" "$RELEASE_DIR"
NOOK_RELEASE_DIR="$WORK/build" ./build-app.sh --universal
APP="$WORK/build/Nook.app"
verify_app() {
    local app="$1" binary="$1/Contents/MacOS/ProjectShelf" plist="$1/Contents/Info.plist"
    lipo "$binary" -verify_arch arm64 x86_64
    local architectures="$(lipo -archs "$binary")" arch
    [[ "$architectures" == "x86_64 arm64" || "$architectures" == "arm64 x86_64" ]]
    for arch in arm64 x86_64; do
        [[ "$(vtool -arch "$arch" -show-build "$binary" | awk '$1 == "minos" {print $2}')" == "14.0" ]]
    done
    codesign --verify --deep --strict "$app"
    plutil -lint "$plist"
    [[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$NOOK_VERSION" ]]
    [[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$NOOK_BUILD" ]]
    [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "local.projectshelf.app" ]]
}
verify_app "$APP"
ditto "$APP" "$STAGING/Nook.app"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/安装说明.txt" <<GUIDE
Nook $NOOK_VERSION
项目留在原处，素材随手可取。

系统要求
macOS 14 Sonoma 或更高版本，支持 Apple 芯片和 Intel Mac。

安装
1. 将“Nook.app”拖到“Applications（应用程序）”。
2. 在应用程序中打开“Nook”。
3. 点击“＋ → 关联项目文件夹”，选择电脑或移动硬盘上的项目目录。

首次打开
这是本地签名版本，未使用 Apple Developer ID 签名，也未经过 Apple 公证。
从网上下载或收到后，macOS 首次打开可能会拦截。
确认安装包来源可信后，可在“系统设置 → 隐私与安全性”中允许打开。

使用
· 默认全局快捷键为 Control + Option + N（⌃⌥N），再次按下可收起；在“设置 → 使用习惯”中可更改或关闭，并选择是否靠近鼠标展开。
· 窗口底部的暂存篮图标可收集文件引用；也可以右键“加入暂存篮”。多选后拖出，清空不会删除原文件。
· 时钟菜单提供当前项目的“最近新增／最近使用”。最近使用仅记录在 Nook 中打开、预览或成功拖出的文件。
· 当前项目监听文件变化自动更新，移动硬盘离线时保留上次索引。
· 双击文件夹进入，⌘↑返回上层。每个项目分别记住目录、视图和滚动位置。
· ⌘点选、⇧连选、空白处拖动框选，⌘A全选、Esc取消；选中多项可一起拖出。
· 点击目录旁的星标收藏，星标菜单可直达收藏目录。
· 撤销按钮或⌘Z撤销本次运行内在Nook完成的移动、重命名、新建空文件夹；冲突时保留文件并提示。
· 拖出到其他应用后，由接收应用决定复制/移动；该操作使用接收应用的撤销功能。
· 从访达拖入，会把原文件实际移动到当前文件夹；同名自动加编号，不覆盖。
· 空格快速预览，右键可以重命名；⌘⇧N新建文件夹。
· 点“－”收成悬浮小图标，拖动图标调整位置，单击展开。
· 移动硬盘拔下后保留索引，重新连接后自动恢复读取。

数据
安装包不包含制作者的项目索引、素材文件、缓存或个人配置。
项目索引保存在你的用户目录：~/Library/Application Support/ProjectShelf
没有云端账户，素材不会自动上传。
GUIDE
IMAGE="$WORK/${OUTPUT:t}"
hdiutil create -volname "Nook 安装" -srcfolder "$STAGING" -format UDZO -fs HFS+ "$IMAGE"
hdiutil verify "$IMAGE"
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$IMAGE"
touch "$WORK/attached"
verify_app "$MOUNT/Nook.app"
binary_hash() { shasum -a 256 "$1/Contents/MacOS/ProjectShelf" | awk '{print $1}'; }
[[ "$(binary_hash "$APP")" == "$(binary_hash "$MOUNT/Nook.app")" ]]
[[ "$(head -n 1 "$MOUNT/安装说明.txt")" == "Nook $NOOK_VERSION" ]]
[[ "$(readlink "$MOUNT/Applications")" == /Applications ]]
diff -qr "$APP" "$MOUNT/Nook.app"
[[ -z "$(find "$MOUNT/Nook.app" -type f ! -path "$MOUNT/Nook.app/Contents/MacOS/ProjectShelf" ! -path "$MOUNT/Nook.app/Contents/Info.plist" ! -path "$MOUNT/Nook.app/Contents/Resources/AppIcon.icns" ! -path "$MOUNT/Nook.app/Contents/_CodeSignature/CodeResources" -print)" ]]
print "Universal binary SHA-256: $(binary_hash "$APP")"
hdiutil detach "$MOUNT"
rm "$WORK/attached"
(
    cd "$WORK"
    shasum -a 256 "${OUTPUT:t}" > "${OUTPUT:t}.sha256"
    shasum -a 256 -c "${OUTPUT:t}.sha256"
)
FINAL="$RELEASE_DIR/Nook.app"
if [[ -e "$FINAL" ]] || [[ -L "$FINAL" ]]; then
    BACKUP="$(mktemp -d "$RELEASE_DIR/.nook-backup.XXXXXXXX")"
    mv "$FINAL" "$BACKUP/Nook.app"
    if ! mv "$APP" "$FINAL"; then
        mv "$BACKUP/Nook.app" "$FINAL"
        rmdir "$BACKUP"
        exit 1
    fi
    print -u2 "Previous app preserved at $BACKUP/Nook.app"
else
    mv "$APP" "$FINAL"
fi
# Preserve any release files already present.
mv -n "$IMAGE" "$OUTPUT"
mv -n "$WORK/${OUTPUT:t}.sha256" "$OUTPUT.sha256"
(
    cd "$RELEASE_DIR"
    shasum -a 256 -c "${OUTPUT:t}.sha256"
)
print "安装包：$OUTPUT"
