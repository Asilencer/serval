#!/bin/zsh

set -euo pipefail

ROOT_DIR="${0:A:h:h}"
cd "$ROOT_DIR"

APP_NAME="${APP_NAME:-Serval}"
PRODUCT_NAME="${PRODUCT_NAME:-Serval}"
BUNDLE_ID="${BUNDLE_ID:-io.github.asilencer.serval}"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M%S)}"
MIN_OS_VERSION="${MIN_OS_VERSION:-14.0}"
SIGN_MODE="${SIGN_MODE:-adhoc}"           # adhoc | developer-id | skip | auto
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
NOTARIZE="${NOTARIZE:-never}"             # never | always | auto
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
APPLE_ID="${APPLE_ID:-}"
APPLE_TEAM_ID="${APPLE_TEAM_ID:-}"
APPLE_APP_SPECIFIC_PASSWORD="${APPLE_APP_SPECIFIC_PASSWORD:-}"

DIST_DIR="$ROOT_DIR/dist"
ARTIFACTS_DIR="$DIST_DIR/build"
APP_DIR="$DIST_DIR/$APP_NAME.app"
DMG_NAME="${APP_NAME// /-}-${APP_VERSION}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
DMG_STAGE_DIR="$ARTIFACTS_DIR/dmg-root"
ICONSET_DIR="$ARTIFACTS_DIR/AppIcon.iconset"
ICON_SOURCE_PATH="$ROOT_DIR/src/Resources/serval-app-icon.png"
HAS_APP_ICON=0

export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT_DIR/.build/ModuleCache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$ROOT_DIR/.build/swiftpm}"

mkdir -p "$DIST_DIR" "$ARTIFACTS_DIR" "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"

typeset -a NOTARY_ARGS
NOTARY_ARGS=()
if [[ -n "$NOTARY_PROFILE" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "$APPLE_ID" && -n "$APPLE_TEAM_ID" && -n "$APPLE_APP_SPECIFIC_PASSWORD" ]]; then
  NOTARY_ARGS=(
    --apple-id "$APPLE_ID"
    --team-id "$APPLE_TEAM_ID"
    --password "$APPLE_APP_SPECIFIC_PASSWORD"
  )
fi

log() {
  printf '[package-dmg] %s\n' "$1"
}

warn() {
  printf '[package-dmg] warning: %s\n' "$1" >&2
}

fail() {
  printf '[package-dmg] error: %s\n' "$1" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "缺少命令: $1"
}

resolve_signing_mode() {
  local detected_identity

  if [[ -z "$SIGNING_IDENTITY" ]]; then
    detected_identity="$(
      security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application:/ { print $2; exit }'
    )"
    if [[ -n "$detected_identity" ]]; then
      SIGNING_IDENTITY="$detected_identity"
    fi
  fi

  case "$SIGN_MODE" in
    developer-id)
      [[ -n "$SIGNING_IDENTITY" ]] || fail "未找到 Developer ID Application 证书，无法生成可分发签名包"
      ;;
    adhoc|skip)
      ;;
    auto)
      if [[ -n "$SIGNING_IDENTITY" ]]; then
        SIGN_MODE="developer-id"
      else
        SIGN_MODE="adhoc"
      fi
      ;;
    *)
      fail "不支持的 SIGN_MODE: $SIGN_MODE"
      ;;
  esac
}

should_notarize() {
  case "$NOTARIZE" in
    always)
      return 0
      ;;
    never)
      return 1
      ;;
    auto)
      [[ "$SIGN_MODE" == "developer-id" && ${#NOTARY_ARGS[@]} -gt 0 ]]
      return
      ;;
    *)
      fail "不支持的 NOTARIZE: $NOTARIZE"
      ;;
  esac
}

build_release() {
  require_cmd swift
  log "构建 release 可执行文件"
  swift build -c release --disable-sandbox
}

resolve_build_paths() {
  local bin_dir
  bin_dir="$(swift build -c release --show-bin-path --disable-sandbox)"
  APP_EXECUTABLE_SOURCE="$bin_dir/$PRODUCT_NAME"
  RESOURCE_BUNDLE_SOURCE="$(
    find "$bin_dir" -maxdepth 1 -type d -name "${PRODUCT_NAME}_*.bundle" | head -n 1
  )"

  [[ -x "$APP_EXECUTABLE_SOURCE" ]] || fail "未找到可执行文件: $APP_EXECUTABLE_SOURCE"
  [[ -d "$RESOURCE_BUNDLE_SOURCE" ]] || fail "未找到资源 bundle，打包后应用会缺资源"
}

generate_icns() {
  require_cmd swift
  require_cmd iconutil
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"

  log "生成应用图标"
  swift - "$ICON_SOURCE_PATH" "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let sourcePath = CommandLine.arguments[1]
let iconsetDir = CommandLine.arguments[2]
let outputURL = URL(fileURLWithPath: iconsetDir, isDirectory: true)
let fileManager = FileManager.default

guard let source = NSImage(contentsOf: URL(fileURLWithPath: sourcePath)) else {
    fputs("failed to load icon source\n", stderr)
    exit(1)
}

let targets: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

let sourceInset = source.size.width * 0.045
let sourceRect = NSRect(
    x: sourceInset,
    y: sourceInset,
    width: source.size.width - sourceInset * 2,
    height: source.size.height - sourceInset * 2
)

for (name, size) in targets {
    let canvas = NSImage(size: NSSize(width: size, height: size))
    canvas.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high
    NSBezierPath(
        roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
        xRadius: size * 0.22,
        yRadius: size * 0.22
    ).addClip()
    source.draw(
        in: NSRect(x: 0, y: 0, width: size, height: size),
        from: sourceRect,
        operation: .sourceOver,
        fraction: 1
    )
    canvas.unlockFocus()

    guard
        let tiff = canvas.tiffRepresentation,
        let rep = NSBitmapImageRep(data: tiff),
        let png = rep.representation(using: .png, properties: [:])
    else {
        fputs("failed to render \(name)\n", stderr)
        exit(1)
    }

    try png.write(to: outputURL.appendingPathComponent(name))
}
SWIFT
}

create_app_bundle() {
  local contents_dir macos_dir resources_dir info_plist icon_path icon_plist_fragment

  contents_dir="$APP_DIR/Contents"
  macos_dir="$contents_dir/MacOS"
  resources_dir="$contents_dir/Resources"
  info_plist="$contents_dir/Info.plist"
  icon_path="$resources_dir/AppIcon.icns"

  rm -rf "$APP_DIR"
  mkdir -p "$macos_dir" "$resources_dir"

  log "组装 .app 包"
  ditto "$APP_EXECUTABLE_SOURCE" "$macos_dir/$PRODUCT_NAME"
  ditto "$RESOURCE_BUNDLE_SOURCE" "$resources_dir/$(basename "$RESOURCE_BUNDLE_SOURCE")"

  if generate_icns && iconutil -c icns "$ICONSET_DIR" -o "$icon_path" >/dev/null 2>&1; then
    HAS_APP_ICON=1
  else
    HAS_APP_ICON=0
    warn "当前环境无法生成 .icns，应用将使用系统默认图标"
    rm -rf "$ICONSET_DIR"
    rm -f "$icon_path"
  fi

  if (( HAS_APP_ICON )); then
    icon_plist_fragment=$'  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>'
  else
    icon_plist_fragment=""
  fi

  cat >"$info_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${PRODUCT_NAME}</string>
${icon_plist_fragment}
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_OS_VERSION}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
EOF
}

codesign_app() {
  [[ "$SIGN_MODE" == "skip" ]] && return 0

  log "签名应用 (${SIGN_MODE})"
  if [[ "$SIGN_MODE" == "developer-id" ]]; then
    codesign --force --sign "$SIGNING_IDENTITY" --timestamp \
      "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"
    codesign --force --deep --sign "$SIGNING_IDENTITY" --options runtime --timestamp \
      "$APP_DIR"
  else
    codesign --force --sign - "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"
    codesign --force --deep --sign - "$APP_DIR"
  fi

  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
}

notarize_app_if_needed() {
  local app_zip

  if ! should_notarize; then
    return 0
  fi

  app_zip="$ARTIFACTS_DIR/${APP_NAME// /-}.zip"
  rm -f "$app_zip"

  log "提交应用 zip 到 Apple notarization"
  ditto -c -k --keepParent "$APP_DIR" "$app_zip"
  xcrun notarytool submit "$app_zip" "${NOTARY_ARGS[@]}" --wait
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
}

create_dmg() {
  rm -rf "$DMG_STAGE_DIR" "$DMG_PATH"
  mkdir -p "$DMG_STAGE_DIR"

  log "生成 DMG 内容目录"
  ditto "$APP_DIR" "$DMG_STAGE_DIR/$APP_NAME.app"
  ln -s /Applications "$DMG_STAGE_DIR/Applications"

  log "创建 DMG"
  if ! hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null; then
    fail "当前环境禁止 hdiutil 创建磁盘镜像，请在本机普通终端执行脚本生成 DMG"
  fi
}

codesign_dmg() {
  [[ "$SIGN_MODE" == "skip" ]] && return 0

  log "签名 DMG (${SIGN_MODE})"
  if [[ "$SIGN_MODE" == "developer-id" ]]; then
    codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG_PATH"
  else
    codesign --force --sign - "$DMG_PATH"
  fi
  codesign --verify --verbose=2 "$DMG_PATH"
}

notarize_dmg_if_needed() {
  if ! should_notarize; then
    return 0
  fi

  log "提交 DMG 到 Apple notarization"
  xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
}

print_summary() {
  local notarized="no"
  if should_notarize; then
    notarized="yes"
  fi

  log "产物已生成"
  log "应用: $APP_DIR"
  log "DMG:  $DMG_PATH"

  if [[ "$SIGN_MODE" == "developer-id" && "$notarized" == "yes" ]]; then
    log "状态: Developer ID 签名 + notarization，可供其他用户安装"
  elif [[ "$SIGN_MODE" == "developer-id" ]]; then
    warn "当前只有 Developer ID 签名，尚未 notarize，Gatekeeper 仍可能拦截"
  elif [[ "$SIGN_MODE" == "adhoc" ]]; then
    warn "当前是 ad-hoc 签名，仅适合本机/测试环境，不适合公开分发"
  else
    warn "当前未签名，仅适合本地调试"
  fi
}

main() {
  require_cmd security
  require_cmd codesign
  require_cmd hdiutil
  require_cmd ditto
  require_cmd xcrun

  resolve_signing_mode
  build_release
  resolve_build_paths
  create_app_bundle
  codesign_app
  notarize_app_if_needed
  create_dmg
  codesign_dmg
  notarize_dmg_if_needed
  print_summary
}

main "$@"
