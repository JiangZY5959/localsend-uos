# LocalSend for UOS（ARM64 / x86_64）

> **本项目不是 LocalSend 官方发行版。**
> 它是在官方 [localsend/localsend](https://github.com/localsend/localsend) **v1.19.1** 源码与二进制基础上，
> 针对 **UOS 20（深度/deepin 系）+ glibc 2.28** 做的重新构建与适配，提供两个架构：
>
> | 架构 | 适用平台 | 安装包 |
> | --- | --- | --- |
> | **aarch64 / arm64** | 飞腾 D3000、鲲鹏、部分麒麟 | `LocalSend-1.19.1-linux-aarch64-uos-glibc228-v1-for-UOS-ARM64.deb` |
> | **x86_64 / amd64** | 兆芯、海光、Intel/AMD 国产整机 | `LocalSend-1.19.1-linux-x86_64-uos-glibc228-v1-for-UOS-x86_64.deb` |
>
> 两个包的 **包名统一为 `org.localsend`**，只在应用菜单显示名上区分：
> `LocalSend for UOS (ARM64)` / `LocalSend for UOS (x86_64)`。
> 因包名相同，**同一台机器只能装其中一个**（跨架构本来也装不了另一个）。
>
> 上游代码版权归 LocalSend 原作者所有，本项目仅提供重新打包脚本与二进制安装包。

## 从 1.18.2 升级到 1.19.1，保留了什么

这次是跟着上游 v1.19.1（2026-12-12 发布）同步升级，**上游新功能全部保留**，
包括：接收页改为横幅提示更新内容、收藏设备指纹校验、JSON 请求体大小限制、
空闲时停止 Logo 旋转动画、大批量文件导入的加载指示、旧内核组播发现修复、
以及 **Linux 下从 Dolphin 等 portal 文件管理器拖入文件** 的修复。

同时保留本项目的全部适配：

- glibc 2.28 兼容（官方 1.19.1 已把 `Pre-Depends` 提到 `libc6 (>= 2.34)`）
- 国产/集成显卡黑屏修复（默认软件渲染）
- 包名 `org.localsend`、菜单名按架构区分、版本号带 `uos1arm` / `uos1x86` 后缀

**重要变化：不再替换拖拽插件。** 1.18.2 时代因为上游 `desktop_drop` 只认
`STRING` + `text/uri-list`，我们自写了 `desktop_drop_tolerant.c` 兼容增强插件来修
微信/WPS 拖入无反应的问题。上游 1.19.1 把 `desktop_drop` 升到 0.8.x，其 Linux
实现已重写并原生支持 `text/plain;charset=utf-8`、`text/plain`、`UTF8_STRING`、
`COMPOUND_TEXT`、`text/uri-list` 以及 `application/vnd.portal.filetransfer`
（通过 `org.freedesktop.portal.FileTransfer` 解析沙箱来源的文件路径）。
因此本版**原样保留官方插件**，不再用旧的 C 插件覆盖，避免丢掉上游新功能。
`desktop_drop_tolerant.c` 仍留在仓库里作为 1.18.2 时代的历史资料。

## 为什么需要它

官方 deb 声明 `Pre-Depends: libc6 (>= 2.34)`，而 UOS 20 的 `libc6` 是 `2.28.36-deepin1`，
直接 `dpkg -i` 会被依赖挡住。

但**只改依赖声明是不够的**——包里 20 个 ELF 逐个核对后，真正需要高版本 glibc 的只有三个，
其中 Rust 核心用了 `log/pow@2.29`、`gettid@2.30`、`stat64@2.33`、`pthread_*@2.34`
等一整套新符号。装得上却一启动就崩，是这个包的典型症状，所以 Rust 核心必须**真编译**，
不能靠改版本号蒙混。

## 两个架构分别怎么做

### aarch64（飞腾 D3000）—— 本机原生编译

| 组件 | 官方包实际需求 | 处理方式 |
| --- | --- | --- |
| `librust_lib_localsend_app.so`（Rust 核心） | 最高 `GLIBC_2.34` | 本机 rustc 1.97.1 原生重编，落地最高 `GLIBC_2.28` |
| `localsend_app`（C++ 启动器） | `__libc_start_main@2.34`、`stat/fstat@2.33` | 版本记录改指 2.17 + `libglibc228_compat.so` 补符号 |
| `libdartjni.so` | 3 个 `pthread_*@2.34` | `patch_versym.py` 改指 2.17 并摘除 2.34 记录 |
| `libflutter_linux_gtk.so`（Flutter 引擎） | `GLIBC_2.18` | 原样复用 |
| 其余插件 `.so`（含 portal 拖拽修复） | ≤ `GLIBC_2.17` | 原样复用 |

### x86_64（兆芯/海光/Intel AMD）—— 在 aarch64 主机上交叉编译

官方 `LocalSend-1.19.1-linux-x86-64.deb` 同样是 Pre-Depends 2.34。x86 版**不用改版本标签硬凑**，
而是用 **glibc 2.28 的 x86_64 sysroot 交叉编译**，产物天生就只要求 2.28：

| 组件 | 官方包实际需求 | 处理方式 |
| --- | --- | --- |
| `librust_lib_localsend_app.so` | `log/pow@2.29`、`stat64@2.33`、`pthread_*@2.34` 等 | **交叉编译**，落地最高 `GLIBC_2.28` |
| `localsend_app`（启动器） | `2.34` / `2.33` 两条记录 | `rename_verneed.py` 都改名为 2.2.5，并用 shim 补 `stat`/`fstat` |
| `libdartjni.so` | 3 个 `pthread_*@2.34` | `patch_versym.py` 改指 2.2.5 并摘除记录 |
| `libflutter_linux_gtk.so` | `GLIBC_2.18` | 原样复用 |

交叉工具链全部从 UOS 官方源就地取得，不污染系统：

```bash
apt-get download gcc-8-x86-64-linux-gnu cpp-8-x86-64-linux-gnu \
  gcc-8-x86-64-linux-gnu-base binutils-x86-64-linux-gnu \
  libgcc-8-dev-amd64-cross libc6-dev-amd64-cross \
  libc6-amd64-cross linux-libc-dev-amd64-cross
# 注意 libc6-amd64-cross 是 2.28-7cross1，正好等于目标 glibc 版本
```

Rust 端只需额外装 `x86_64-unknown-linux-gnu` target，依赖本身是纯 Rust
（rustls + ring，不碰系统 OpenSSL），所以不需要目标架构的任何开发库。

## 两个架构都做的四件事

1. **重新编译 Rust 核心**
   用 rustup 装 **1.97.1**（与官方 `.so` 里 `.comment` 记录的编译器版本一致，
   保证 flutter_rust_bridge 的 ABI 对齐）。

2. **修复启动器 / dartjni 的 ELF 版本标签**（`patch_versym.py` / `rename_verneed.py`）
   ELF 加载器会逐条校验 `.gnu.version_r`，只改符号指向不够，必须把残留的
   `GLIBC_2.34` 依赖记录一并从链上摘掉或改名，否则照样报
   `version GLIBC_2.34 not found`。
   **改名时必须同步更新 `vernaux.vna_hash`**（SysV ELF hash），动态链接器按 hash
   比对版本名，只改字符串偏移会报 `version GLIBC_2.17 not found`——这个坑在
   1.18.2 的 x86 包里潜伏着，1.19.1 的实机测试才暴露出来。

3. **补 `stat` / `fstat`（1.19.1 新增）**
   上游 1.19.1 的启动器加了软件渲染崩溃检测（`fd_matches_path`），用到了
   `stat`/`fstat`。这两个符号 glibc 2.33 起才直接导出，2.28 只有
   `__xstat`/`__fxstat`，无法靠改版本标签解决。
   做法是编译一个极小的 `libglibc228_compat.so`（`glibc228_compat.c`，
   内部直接走 `SYS_newfstatat` / `SYS_fstat`），由 wrapper 用 `LD_PRELOAD` 注入，
   官方启动器二进制原样保留。

4. **修复国产 GPU 黑屏**
   国产/集成显卡（景嘉微 JM9100、兆芯集成、Innosilicon mwv207 等）常常没有
   Flutter 可用的 EGL，引擎建不出 OpenGL 上下文，窗口就是一片黑。
   解决方式是默认注入 `FLUTTER_LINUX_RENDERER=software` 走 Skia 软件渲染：
   真实二进制改名为 `localsend_app.real`，用同名 wrapper 脚本转发，
   从菜单、托盘、终端或开机自启动都能生效。
   上游 1.19.1 自己也加了渲染崩溃后的自动回退机制，与本 wrapper 兼容。

## 下载现成安装包

- **GitHub Releases**：<https://github.com/JiangZY5959/localsend-uos/releases>
  - `v1.19.1-uos1arm`（aarch64 / 飞腾、鲲鹏）← 本版
  - `v1.19.1-uos1x86`（x86_64）← 本版
  - `v1.18.2-uos3arm` / `v1.18.2-uos3x86` 保留为历史存档
- **GitCode**：仓库 `dist` 分支里直接取 deb
  <https://gitcode.com/gcw_6ciOFeue/localsend-uos/tree/dist>

## 安装

先确认自己的架构：

```bash
uname -m      # aarch64 = 飞腾/鲲鹏；x86_64 = 兆芯/海光/Intel AMD
```

然后装对应的包：

```bash
# 飞腾 D3000 / ARM64
sudo dpkg -i LocalSend-1.19.1-linux-aarch64-uos-glibc228-v1-for-UOS-ARM64.deb

# x86_64
sudo dpkg -i LocalSend-1.19.1-linux-x86_64-uos-glibc228-v1-for-UOS-x86_64.deb
```

依赖（UOS 桌面版通常已自带，无需 `apt -f install`）：
`libayatana-appindicator3-1`、`libayatana-ido3-0.4-0`、`libegl1`、
`libgles2`、`xdg-user-dirs`。

装完会生成 `/usr/bin/localsend_app` 软链接和应用菜单图标。
包名为 `org.localsend`，版本号 ARM64 标 `1.19.1+66.uos1arm`、
x86_64 标 `1.19.1+66.uos1x86`，与官方包区分。

## 验证结果

**aarch64（飞腾 D3000 / UOS 20 实机，1.19.1）**

- 全包 20 个 ELF 逐个用 `check_elf_versions.py` 校验：**无任何超过 GLIBC_2.28 的符号**
- 实跑：无 `version ... not found`、无 undefined symbol；Rust 核心在 53317 端口起 HTTPS 服务
- 界面：900×600 窗口完整渲染（接收/发送/设置侧栏、设备名、通过链接接收），**不是黑屏**
- 官方新版拖拽插件在位，`application/vnd.portal.filetransfer` 目标保留

**x86_64（aarch64 主机交叉构建，静态校验）**

- 全包 ELF 同样无超过 GLIBC_2.28 的符号；启动器 / dartjni 无残留 2.34、2.33 记录
- Rust 核心由 glibc 2.28 的 x86_64 sysroot 编译，版本记录最高 `GLIBC_2.28`
- `libglibc228_compat.so` 仅依赖 `GLIBC_2.2.5`
- ⚠️ 本机是 aarch64 且无 qemu，x86 包**未做真机运行验证**，请在 x86 UOS 上实测；
  若有问题请附 `localsend_app 2>&1 | head -50` 提 issue

## 自己重建一份

### aarch64（原生）

```bash
# 1. 拿源码与官方 deb
curl -L -o localsend-src.tar.gz https://github.com/localsend/localsend/archive/refs/tags/v1.19.1.tar.gz
tar xzf localsend-src.tar.gz && cd localsend-1.19.1
curl -L -o official.deb https://github.com/localsend/localsend/releases/download/v1.19.1/LocalSend-1.19.1-linux-arm-64.deb

# 2. 装 Rust 1.97.1（国内建议走 rsproxy 镜像）
export RUSTUP_DIST_SERVER=https://rsproxy.cn RUSTUP_UPDATE_ROOT=https://rsproxy.cn/rustup
rustup toolchain install 1.97.1 --profile minimal

# 3. crates 镜像（index.crates.io 在部分网络下会超时）
mkdir -p ~/.cargo && cat > ~/.cargo/config.toml <<'EOF'
[source.crates-io]
replace-with = "rsproxy-sparse"
[source.rsproxy-sparse]
registry = "sparse+https://rsproxy.cn/index/"
EOF

# 4. 编译 Rust 核心 + 解包 + 打包
cargo build --release -p rust_lib_localsend_app
dpkg-deb -x official.deb root
dpkg-deb -e official.deb DEBIAN_orig
BUILD_DIR=<解包目录> bash build_deb.sh \
  target/release/librust_lib_localsend_app.so \
  LocalSend-1.19.1-linux-aarch64-uos-glibc228-v1-for-UOS-ARM64.deb
```

两个脚本都支持 `PKGNAME`（默认 `org.localsend`）、`APPTITLE`（菜单显示名）、
`VERSION` 与 `BUILD_DIR` 环境变量覆盖。

### x86_64（同机交叉）

```bash
# 1. 交叉工具链（解包到独立目录，不装进系统）
mkdir -p tc && for d in *.deb; do dpkg-deb -x "$d" tc; done

# 2. Rust 加 x86_64 target
rustup toolchain install 1.97.1 --profile minimal --target x86_64-unknown-linux-gnu

# 3. cargo 配置交叉链接器
cat >> ~/.cargo/config.toml <<'EOF'
[target.x86_64-unknown-linux-gnu]
linker = "x86_64-cc-wrap"      # 包 --sysroot 的 gcc 包装脚本
ar = "x86_64-w-ar"
EOF

# 4. 编译 + 打包
bash build_deb_x86.sh
```

`build_deb_x86.sh` 默认构建根目录 `/home/uos/localsend-1.19.1`；
设 `SKIP_RUST=1` 可跳过 Rust 编译只用现成 `.so` 重打包。
aarch64 的 `build_deb.sh` 默认 `/home/uos/localsend-1.19.1/arm`，
可用 `BUILD_DIR` 覆盖。

### 仓库里的脚本

| 文件 | 用途 |
| --- | --- |
| `build_deb.sh` / `build_deb_x86.sh` | 两个架构的完整打包脚本 |
| `patch_versym.py` | 把指定符号的 versym 索引改指低版本记录，并摘除空记录 |
| `rename_verneed.py` | 把版本记录改名，**同步维护 vna_hash** |
| `glibc228_compat.c` | 为启动器补 `stat`/`fstat` 的 LD_PRELOAD shim |
| `check_elf_versions.py` | 构建后逐个 ELF 校验是否有超标 glibc 符号 |
| `desktop_drop_tolerant.c` | 1.18.2 时代的拖拽兼容插件（本版已不再使用，仅存档） |

### 几个踩过的坑

- **`/tmp` 太小**：本机 `/tmp` 只有 10MB，`dpkg-deb` 压缩会失败，两个脚本都把 `TMPDIR` 指到了构建目录。
- **别直接 `rm -rf` 重建目录**：脚本用幂等覆盖（`mkdir + cp -a`）；强杀 `rustup` 会清空已装 toolchain。
- **交叉 gcc 找不到 `libgcc_s.so.1`**：`libc6-amd64-cross` 不含它，需从目标架构的 `libgcc-s1` 里补进 sysroot。
- **交叉 binutils 起不来**：`ar/as/ld` 依赖主机侧 `libbfd-*.so`，要设 `LD_LIBRARY_PATH` 到工具链自己的 lib 目录（脚本已做包装）。
- **`gettid` 在 glibc 2.28 不存在**：交叉编译后它是**弱**引用且无版本需求，运行时解析为空时自动回退 `syscall`，安全。
- **改版本记录必须更新 hash**：见上文第 2 点，只改 `.dynstr` 偏移会报 `version not found`。

## 已知问题

- **x86_64 包未经真机验证**：本机构建环境是 aarch64 且无 qemu-user，只做了静态校验。
- 软件渲染靠 CPU 绘制：静态 UI 完全够用；想试硬件渲染可 `FLUTTER_LINUX_RENDERER=opengl localsend_app`。
- 启动时可能出现 `Failed to read XDG desktop portal settings` 等 GLib/GVariant 警告，
  这是 UOS 缺少对应 portal 设置项导致的非致命警告，不影响收发文件。

## 许可与致谢

- 上游 LocalSend 使用 **Apache-2.0**，见 [其仓库 LICENSE](https://github.com/localsend/localsend/blob/main/app/LICENSE)。
- 本仓库中的打包脚本同样以 Apache-2.0 发布，可自由使用与修改。
- 感谢 LocalSend 原作者 Tien Do Nam 及社区做出的优秀开源项目；
  本适配仅为在国产平台（UOS + 飞腾/兆芯/海光）上运行而做的二次构建，与官方团队无关。

## 免责声明

本项目提供的安装包按"原样"提供，不保证在任何环境下都能正常工作，
使用前请自行评估风险。若有问题，欢迎提 issue 并附上：

```bash
DISPLAY=:0 localsend_app 2>&1 | head -50
```
