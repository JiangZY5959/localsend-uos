#!/bin/bash
# 在 UOS 20 / 飞腾 D3000 (aarch64, glibc 2.28) 上重建 LocalSend 1.19.1 deb
# 用法: bash build_deb.sh <本机重编的 librust_lib_localsend_app.so> <输出 deb 路径>
#
# 与 1.18.2 版的重要区别：
#   * 上游 desktop_drop 升到 0.8.x，已原生支持 text/plain、UTF8_STRING、
#     application/vnd.portal.filetransfer 等来源，因此**不再替换拖拽插件**，
#     保留官方插件的全部新功能。
#   * 官方 C++ 启动器用 glibc 2.33+ 编译，引用 stat/fstat@GLIBC_2.33；
#     glibc 2.28 没有这两个符号，用 libglibc228_compat.so + LD_PRELOAD 补齐。
set -euo pipefail

BUILD="${BUILD_DIR:-/home/uos/localsend-1.19.1/arm}"
HERE="$(cd "$(dirname "$0")" && pwd)"
NEW_RUST_SO="${1:?需要本机重编的 librust_lib_localsend_app.so}"
OUT="${2:-$BUILD/../LocalSend-1.19.1-linux-aarch64-uos-glibc228-v1-for-UOS-ARM64.deb}"
VERSION="${VERSION:-1.19.1+66.uos1arm}"
PKGNAME="${PKGNAME:-org.localsend}"
APPTITLE="${APPTITLE:-LocalSend for UOS (ARM64)}"
PY=/home/uos/.workbuddy/binaries/python/versions/3.13.12/bin/python3
PATCH="$HERE/patch_versym.py"
RENAME="$HERE/rename_verneed.py"
SHIM_SRC="$HERE/glibc228_compat.c"

# 本机 /tmp 为 10MB tmpfs，dpkg-deb 压缩需要大临时空间
export TMPDIR="${TMPDIR:-$BUILD/../tmp}"
mkdir -p "$TMPDIR"

cd "$BUILD"
mkdir -p pkg
cp -a root/. pkg/          # 幂等覆盖，不做整体删除
mkdir -p pkg/DEBIAN

# 1) 用本机重新编译的 Rust 核心替换官方版本（产物最高 GLIBC_2.28）
install -m 644 "$NEW_RUST_SO" pkg/opt/localsend_app/lib/librust_lib_localsend_app.so

# 2) glibc 2.28 兼容 shim：为启动器补 stat/fstat（2.33 才有直接导出）
gcc -shared -fPIC -O2 -Wl,-soname,libglibc228_compat.so \
  -o "$BUILD/libglibc228_compat.so" "$SHIM_SRC"
install -m 644 "$BUILD/libglibc228_compat.so" \
  pkg/opt/localsend_app/lib/libglibc228_compat.so

# 3) 启动器版本记录
#    __libc_start_main@2.34 -> 2.17（ABI 未变）
$PY "$PATCH" pkg/opt/localsend_app/localsend_app __libc_start_main GLIBC_2.17
#    stat/fstat@2.33 -> 2.17（同步修 vna_hash，否则 ld.so 仍报 version not found）
$PY "$RENAME" pkg/opt/localsend_app/localsend_app GLIBC_2.33 GLIBC_2.17

# 4) libdartjni.so: 三个 pthread_* 被标成 2.34，改指 2.17 并摘掉 2.34 记录
for s in pthread_key_create pthread_key_delete pthread_setspecific; do
  $PY "$PATCH" pkg/opt/localsend_app/lib/libdartjni.so "$s" GLIBC_2.17
done

# 5) 国产 GPU（景嘉微/Innosilicon mwv207 等）没有 Flutter 可用的 EGL，
#    默认黑屏。真实二进制改名为 .real，wrapper 强制软件渲染并预载 shim。
rm -f pkg/opt/localsend_app/localsend_app.real
mv pkg/opt/localsend_app/localsend_app pkg/opt/localsend_app/localsend_app.real
cat > pkg/opt/localsend_app/localsend_app <<'EOF'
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
chmod 755 pkg/opt/localsend_app/localsend_app

# 6) 控制文件：libc6 地板降到 2.28，包名统一为 org.localsend
SIZE=$(du -sk pkg | cut -f1)
sed -e "s/^Package:.*/Package: $PKGNAME/" \
    -e "s/^Pre-Depends:.*/Pre-Depends: libc6 (>= 2.28)/" \
    -e "s/^Installed-Size:.*/Installed-Size: $SIZE/" \
    -e "s/^Version:.*/Version: $VERSION/" \
    DEBIAN_orig/control > pkg/DEBIAN/control

# 6.5) 应用菜单显示名区分架构（包名相同，靠 Name 区分）
sed -i "s/^Name=.*/Name=$APPTITLE/" pkg/usr/share/applications/*.desktop

cp DEBIAN_orig/postinst DEBIAN_orig/postrm pkg/DEBIAN/
chmod 755 pkg/DEBIAN/postinst pkg/DEBIAN/postrm
chmod 644 pkg/DEBIAN/control

# 7) 重新打包
dpkg-deb --build --root-owner-group -Zxz pkg "$OUT"
echo "== 产物 =="
ls -lh "$OUT"
