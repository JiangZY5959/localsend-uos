#!/bin/bash
# 在 UOS 20 (aarch64 主机) 上重建 LocalSend x86_64 deb，适配 glibc 2.28
# 用法: bash build_deb_x86.sh
# 依赖:
#   - 交叉工具链 /home/uos/localsend-x86/tc (gcc-8 x86_64 + libc6-amd64-cross 2.28)
#   - Rust 1.97.1 + x86_64 target (/home/uos/localsend-x86/rustup)
set -euo pipefail

BASE="${BUILD_DIR:-/home/uos/localsend-x86}"
SRC="${SRC_DIR:-/home/uos/localsend-build/localsend-1.18.2}"
PLUGIN_SRC="${PLUGIN_SRC:-/home/uos/localsend-build/plugins/desktop_drop_tolerant.c}"
PATCH="${PATCH_PY:-/home/uos/localsend-build/patch_versym.py}"
VERSION="${VERSION:-1.18.2+64.uos3x86}"
PKGNAME="${PKGNAME:-org.localsend}"
APPTITLE="${APPTITLE:-LocalSend for UOS (x86_64)}"
OUT="${1:-$BASE/LocalSend-1.18.2-linux-amd64-uos-glibc228-v1-for-UOS-x86_64.deb}"
PY=/home/uos/.workbuddy/binaries/python/versions/3.13.12/bin/python3
TC=$BASE/tc
RUST=$BASE/rustup/toolchains/1.97.1-aarch64-unknown-linux-gnu/bin

# 本机 /tmp 是 10MB tmpfs，dpkg-deb 压缩需要大临时空间
export TMPDIR="$BASE/tmp"
mkdir -p "$TMPDIR"

# ---------- 1) 交叉编译 Rust 核心（纯 Rust 依赖，无需交叉系统库） ----------
export RUSTUP_HOME=$BASE/rustup CARGO_HOME=$BASE/cargo RUSTUP_TOOLCHAIN=1.97.1
export PATH="$TC/usr/bin:$BASE/cargo/bin:$PATH"
export CC_x86_64_unknown_linux_gnu=x86_64-cc-wrap
export CXX_x86_64_unknown_linux_gnu=x86_64-cc-wrap
export AR_x86_64_unknown_linux_gnu=x86_64-w-ar

if [ "${SKIP_RUST:-0}" != "1" ]; then
  ( cd "$SRC" && "$RUST/cargo" build --release -p rust_lib_localsend_app \
      --target x86_64-unknown-linux-gnu )
fi
RUST_SO="$SRC/target/x86_64-unknown-linux-gnu/release/librust_lib_localsend_app.so"

# ---------- 2) 交叉编译拖拽兼容增强插件 ----------
G=$TC/usr/lib/gcc-cross/x86_64-linux-gnu/8
export LD_LIBRARY_PATH=$TC/usr/lib/aarch64-linux-gnu
"$TC/usr/bin/x86_64-linux-gnu-gcc-8" --sysroot=$TC -B$G -L$TC/usr/x86_64-linux-gnu/lib \
  -shared -fPIC -O2 -Wl,-soname,libdesktop_drop_plugin.so \
  -o "$BASE/libdesktop_drop_plugin_x86_64.so" \
  "$PLUGIN_SRC" \
  -L"$BASE/root/opt/localsend_app/lib" -l:libflutter_linux_gtk.so

# ---------- 3) 铺包（幂等覆盖） ----------
cd "$BASE"
mkdir -p pkg
cp -a root/. pkg/
mkdir -p pkg/DEBIAN

install -m 644 "$RUST_SO" pkg/opt/localsend_app/lib/librust_lib_localsend_app.so
install -m 644 libdesktop_drop_plugin_x86_64.so pkg/opt/localsend_app/lib/libdesktop_drop_plugin.so

# 3.1) 启动器：唯一一条 GLIBC_2.34 记录只被 __libc_start_main 引用，
#      该函数 ABI 自 2.2.5 未变，直接把版本记录改名即可。
$PY rename_verneed.py pkg/opt/localsend_app/localsend_app GLIBC_2.34 GLIBC_2.2.5

# 3.2) libdartjni.so: 三个 pthread_* 被标成 2.34（2.34 起 libpthread 并入 libc），
#      ABI 未变，改指 2.2.5 并摘掉 2.34 记录。
for s in pthread_key_create pthread_key_delete pthread_setspecific; do
  $PY "$PATCH" \
    pkg/opt/localsend_app/lib/libdartjni.so "$s" GLIBC_2.2.5 || true
done

# 3.3) 国产/集成显卡无 Flutter 可用 EGL → 默认黑屏，wrapper 强制软件渲染
rm -f pkg/opt/localsend_app/localsend_app.real
if head -c2 pkg/opt/localsend_app/localsend_app | grep -q '#!'; then
  :   # 已经是 wrapper（重复执行时），跳过
else
  mv pkg/opt/localsend_app/localsend_app pkg/opt/localsend_app/localsend_app.real
  cat > pkg/opt/localsend_app/localsend_app <<'EOF'
#!/bin/sh
# UOS + 国产/集成显卡（景嘉微、兆芯集成、Innosilicon mwv207 等，无 Flutter 可用的 EGL）
# 下 Flutter 默认 OpenGL 渲染会黑屏，这里默认强制软件渲染。
# 如需恢复硬件渲染：export FLUTTER_LINUX_RENDERER=opengl
: "${FLUTTER_LINUX_RENDERER:=software}"
export FLUTTER_LINUX_RENDERER
SELF=$(readlink -f "$0" 2>/dev/null || echo "$0")
exec "$(dirname "$SELF")/localsend_app.real" "$@"
EOF
  chmod 755 pkg/opt/localsend_app/localsend_app
fi

# ---------- 4) 控制文件：libc6 地板降到 2.28，包名统一为 org.localsend ----------
SIZE=$(du -sk pkg | cut -f1)
sed -e "s/^Package:.*/Package: $PKGNAME/" \
    -e "s/^Pre-Depends:.*/Pre-Depends: libc6 (>= 2.28)/" \
    -e "s/^Installed-Size:.*/Installed-Size: $SIZE/" \
    -e "s/^Version:.*/Version: $VERSION/" \
    DEBIAN_orig/control > pkg/DEBIAN/control

# 4.1) 应用菜单显示名区分架构（包名相同，靠 Name 区分）
sed -i "s/^Name=.*/Name=$APPTITLE/" pkg/usr/share/applications/localsend_app.desktop

cp DEBIAN_orig/postinst DEBIAN_orig/postrm pkg/DEBIAN/ 2>/dev/null || cp DEBIAN_orig/postinst pkg/DEBIAN/
chmod 755 pkg/DEBIAN/postinst
[ -f pkg/DEBIAN/postrm ] && chmod 755 pkg/DEBIAN/postrm
chmod 644 pkg/DEBIAN/control

# ---------- 5) 打包 ----------
dpkg-deb --build --root-owner-group -Zxz pkg "$OUT"
echo "== 产物 =="
ls -lh "$OUT"
