#!/bin/bash
# 在 UOS 20 (aarch64 主机) 上交叉重建 LocalSend 1.19.1 x86_64 deb，适配 glibc 2.28
# 用法: bash build_deb_x86.sh [输出 deb 路径]
#
# 与 1.18.2 版的重要区别：
#   * 上游 desktop_drop 0.8.x 已原生修复非标准来源拖拽，**不再替换拖拽插件**；
#   * 官方启动器引用 stat/fstat@GLIBC_2.33，用 libglibc228_compat.so + LD_PRELOAD 补齐。
set -euo pipefail

BASE="${BUILD_DIR:-/home/uos/localsend-1.19.1}"
SRC="${SRC_DIR:-$BASE/localsend-1.19.1}"
HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="${VERSION:-1.19.1+66.uos1x86}"
PKGNAME="${PKGNAME:-org.localsend}"
APPTITLE="${APPTITLE:-LocalSend for UOS (x86_64)}"
OUT="${1:-$BASE/LocalSend-1.19.1-linux-x86_64-uos-glibc228-v1-for-UOS-x86_64.deb}"
PY=/home/uos/.workbuddy/binaries/python/versions/3.13.12/bin/python3
PATCH="$HERE/patch_versym.py"
RENAME="$HERE/rename_verneed.py"
SHIM_SRC="$HERE/glibc228_compat.c"
TC=$BASE/tc
RUST=$BASE/rustup/toolchains/1.97.1-aarch64-unknown-linux-gnu/bin

# 本机 /tmp 是 10MB tmpfs，dpkg-deb 压缩需要大临时空间
export TMPDIR="${TMPDIR:-$BASE/tmp}"
mkdir -p "$TMPDIR"

# ---------- 1) 交叉编译 Rust 核心（纯 Rust 依赖，无需交叉系统库） ----------
export RUSTUP_HOME=$BASE/rustup CARGO_HOME=$BASE/cargo RUSTUP_TOOLCHAIN=1.97.1
export PATH="$TC/usr/bin:$BASE/cargo/bin:$PATH"
export CC_x86_64_unknown_linux_gnu=x86_64-cc-wrap
export CXX_x86_64_unknown_linux_gnu=x86_64-cc-wrap
export AR_x86_64_unknown_linux_gnu=x86_64-w-ar
export LD_LIBRARY_PATH=$TC/usr/lib/aarch64-linux-gnu

if [ "${SKIP_RUST:-0}" != "1" ]; then
  ( cd "$SRC" && "$RUST/cargo" build --release -p rust_lib_localsend_app \
      --target x86_64-unknown-linux-gnu )
fi
RUST_SO="$SRC/target/x86_64-unknown-linux-gnu/release/librust_lib_localsend_app.so"

# ---------- 2) 交叉编译 glibc 2.28 兼容 shim ----------
"$TC/usr/bin/x86_64-cc-wrap" -shared -fPIC -O2 \
  -Wl,-soname,libglibc228_compat.so \
  -o "$BASE/libglibc228_compat_x86_64.so" "$SHIM_SRC"

# ---------- 3) 铺包（幂等覆盖） ----------
cd "$BASE"
mkdir -p x86/pkg
cp -a x86/root/. x86/pkg/
mkdir -p x86/pkg/DEBIAN
PKG=x86/pkg

install -m 644 "$RUST_SO" $PKG/opt/localsend_app/lib/librust_lib_localsend_app.so
install -m 644 "$BASE/libglibc228_compat_x86_64.so" \
  $PKG/opt/localsend_app/lib/libglibc228_compat.so

# 3.1) 启动器：GLIBC_2.34 / GLIBC_2.33 记录都改名为已存在的 GLIBC_2.2.5
#      （rename_verneed.py 同步维护 vna_hash，否则 ld.so 报 version not found）
$PY "$RENAME" $PKG/opt/localsend_app/localsend_app GLIBC_2.34 GLIBC_2.2.5
$PY "$RENAME" $PKG/opt/localsend_app/localsend_app GLIBC_2.33 GLIBC_2.2.5

# 3.2) libdartjni.so: 三个 pthread_* 改指 2.2.5 并摘掉 2.34 记录
for s in pthread_key_create pthread_key_delete pthread_setspecific; do
  $PY "$PATCH" $PKG/opt/localsend_app/lib/libdartjni.so "$s" GLIBC_2.2.5
done

# 3.3) 国产/集成显卡无 Flutter 可用 EGL → 默认黑屏，wrapper 强制软件渲染并预载 shim
rm -f $PKG/opt/localsend_app/localsend_app.real
mv $PKG/opt/localsend_app/localsend_app $PKG/opt/localsend_app/localsend_app.real
cat > $PKG/opt/localsend_app/localsend_app <<'EOF'
#!/bin/sh
# UOS + 国产/集成显卡（景嘉微、Innosilicon mwv207 等，无 Flutter 可用的 EGL）
# 下 Flutter 默认 OpenGL 渲染会黑屏，这里默认强制软件渲染。
# 如需恢复硬件渲染：export FLUTTER_LINUX_RENDERER=opengl
: "${FLUTTER_LINUX_RENDERER:=software}"
export FLUTTER_LINUX_RENDERER
SELF=$(readlink -f "$0" 2>/dev/null || echo "$0")
DIR=$(dirname "$SELF")
# 官方启动器引用 stat/fstat@GLIBC_2.33，glibc 2.28 无此符号；
# 用兼容 shim 补上（见 glibc228_compat.c）。
LD_PRELOAD="$DIR/lib/libglibc228_compat.so${LD_PRELOAD:+:$LD_PRELOAD}"
export LD_PRELOAD
exec "$DIR/localsend_app.real" "$@"
EOF
chmod 755 $PKG/opt/localsend_app/localsend_app

# ---------- 4) 控制文件：libc6 地板降到 2.28，包名统一为 org.localsend ----------
SIZE=$(du -sk $PKG | cut -f1)
sed -e "s/^Package:.*/Package: $PKGNAME/" \
    -e "s/^Pre-Depends:.*/Pre-Depends: libc6 (>= 2.28)/" \
    -e "s/^Installed-Size:.*/Installed-Size: $SIZE/" \
    -e "s/^Version:.*/Version: $VERSION/" \
    x86/DEBIAN_orig/control > $PKG/DEBIAN/control

# 4.1) 应用菜单显示名区分架构
sed -i "s/^Name=.*/Name=$APPTITLE/" $PKG/usr/share/applications/*.desktop

cp x86/DEBIAN_orig/postinst x86/DEBIAN_orig/postrm $PKG/DEBIAN/ 2>/dev/null || \
  cp x86/DEBIAN_orig/postinst $PKG/DEBIAN/
chmod 755 $PKG/DEBIAN/postinst
[ -f $PKG/DEBIAN/postrm ] && chmod 755 $PKG/DEBIAN/postrm
chmod 644 $PKG/DEBIAN/control

# ---------- 5) 打包 ----------
dpkg-deb --build --root-owner-group -Zxz $PKG "$OUT"
echo "== 产物 =="
ls -lh "$OUT"
