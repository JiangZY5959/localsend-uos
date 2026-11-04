# LocalSend for UOS（ARM64 / x86_64）

> **本项目不是 LocalSend 官方发行版。**
> 它是在官方 [localsend/localsend](https://github.com/localsend/localsend) **v1.18.2** 源码与二进制基础上，
> 针对 **UOS 20（深度/deepin 系）+ glibc 2.28** 做的重新构建与适配，提供两个架构：
>
> | 架构 | 适用平台 | 安装包 |
> | --- | --- | --- |
> | **aarch64 / arm64** | 飞腾 D3000、鲲鹏、部分麒麟 | `LocalSend-1.18.2-linux-aarch64-uos-glibc228-v3-for-UOS-ARM64.deb` |
> | **x86_64 / amd64** | 兆芯、海光、Intel/AMD 国产整机 | `LocalSend-1.18.2-linux-x86_64-uos-glibc228-v1-for-UOS-x86_64.deb` |
>
> 两个包的 **包名统一为 `org.localsend`**，只在应用菜单显示名上区分：
> `LocalSend for UOS (ARM64)` / `LocalSend for UOS (x86_64)`。
> 因包名相同，**同一台机器只能装其中一个**（跨架构本来也装不了另一个）。
>
> 上游代码版权归 LocalSend 原作者所有，本项目仅提供重新打包脚本与二进制安装包。

## 为什么需要它

官方 deb 声明 `Pre-Depends: libc6 (>= 2.31)`，而 UOS 20 的 `libc6` 是 `2.28.36-deepin1`，
直接 `dpkg -i` 会被依赖挡住。

但**只改依赖声明是不够的**——包里 17 个 ELF 逐个核对后，真正需要高版本 glibc 的只有两三个，
其中 Rust 核心用了 `log/pow@2.29`、`gettid@2.30`、`stat64@2.33`、`pthread_*@2.34`
等一整套新符号。装得上却一启动就崩，是这个包的典型症状，所以 Rust 核心必须**真编译**，
不能靠改版本号蒙混。

## 两个架构分别怎么做

### aarch64（飞腾 D3000）—— 本机原生编译

| 组件 | 官方包实际需求 | 处理方式 |
| --- | --- | --- |
| `librust_lib_localsend_app.so`（Rust 核心） | 最高 `GLIBC_2.34` | 本机 rustc 1.97.1 原生重编 |
| `localsend_app`（C++ 启动器） | 仅 `__libc_start_main@2.34` | `patch_versym.py` 改写版本标签 |
| `libflutter_linux_gtk.so`（Flutter 引擎） | `GLIBC_2.18` | 原样复用 |
| 其余插件 `.so` | ≤ `GLIBC_2.17` | 原样复用 |

### x86_64（兆芯/海光/Intel AMD）—— 在 aarch64 主机上交叉编译

官方 `LocalSend-1.18.2-linux-x86-64.deb` 同样是 Pre-Depends 2.31。x86 版**不用改版本标签硬凑**，
而是用 **glibc 2.28 的 x86_64 sysroot 交叉编译**，产物天生就只要求 2.28：

| 组件 | 官方包实际需求 | 处理方式 |
| --- | --- | --- |
| `librust_lib_localsend_app.so` | `log/pow@2.29`、`stat64@2.33`、`pthread_*@2.34` 等 | **交叉编译**，落地最高 `GLIBC_2.28` |
| `localsend_app`（启动器） | 仅 `__libc_start_main@2.34` | `rename_verneed.py` 把该版本记录改名为 2.2.5 |
| `libdartjni.so` | 仅 3 个 `pthread_*@2.34` | `patch_versym.py` 改指 2.2.5 并摘除 2.34 记录 |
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

## 两个架构都做的三件事

1. **重新编译 Rust 核心**
   用 rustup 装 **1.97.1**（与官方 `.so` 里 `.comment` 记录的编译器版本一致，
   保证 flutter_rust_bridge 的 ABI 对齐）。

2. **修复启动器 / dartjni 的 ELF 版本标签**（`patch_versym.py` / `rename_verneed.py`）
   ELF 加载器会逐条校验 `.gnu.version_r`，只改符号指向不够，必须把残留的
   `GLIBC_2.34` 依赖记录一并从链上摘掉或改名，否则照样报
   `version GLIBC_2.34 not found`。

3. **修复国产 GPU 黑屏**
   国产/集成显卡（景嘉微 JM9100、兆芯集成、Innosilicon mwv207 等）常常没有
   Flutter 可用的 EGL，引擎建不出 OpenGL 上下文，窗口就是一片黑。
   解决方式是默认注入 `FLUTTER_LINUX_RENDERER=software` 走 Skia 软件渲染：
   真实二进制改名为 `localsend_app.real`，用同名 wrapper 脚本转发，
   从菜单、托盘、终端或开机自启动都能生效。

## 下载现成安装包

- **GitHub Releases**：<https://github.com/JiangZY5959/localsend-uos/releases>
  - `v1.18.2-uos3arm`（aarch64 / 飞腾、鲲鹏）
  - `v1.18.2-uos3x86`（x86_64）
- **GitCode**：仓库 `dist` 分支里直接取 deb
  <https://gitcode.com/gcw_6ciOFeue/localsend-uos/tree/dist>

## 安装

先确认自己的架构：

```bash
uname -m      # aarch64 = 飞腾/鲲鹏；x86_64 = 兆芯/海光/Intel AMD
```

然后装对应的包：

```bash
# 飞腾 D3000
sudo dpkg -i LocalSend-1.18.2-linux-aarch64-uos-glibc228-v3-for-UOS-ARM64.deb

# x86_64
sudo dpkg -i LocalSend-1.18.2-linux-x86_64-uos-glibc228-v1-for-UOS-x86_64.deb
```

依赖（UOS 桌面版通常已自带，无需 `apt -f install`）：
`libappindicator3-1 | libayatana-appindicator3-1`、`libayatana-ido3-0.4-0`、
`gir1.2-ayatanaappindicator3-0.1`、`xdg-user-dirs`。

装完会生成 `/usr/bin/localsend_app` 软链接和 `/usr/share/applications/localsend_app.desktop`，
应用菜单里会出现图标。包名为 `org.localsend`，版本号 ARM64 标 `1.18.2+64.uos3arm`、
x86_64 标 `1.18.2+64.uos3x86`，与官方包区分。

## 验证结果

**aarch64（飞腾 D3000 / UOS 20 实机）**

- 全包 ELF 最高 glibc 需求：**2.28**
- `ldd -r`：缺失符号 0、版本错误 0
- 实跑：Rust 核心在 53317 端口正常起 HTTPS 服务，协商 **TLS 1.3**
- 界面：软件渲染下完整渲染，GL 相关错误 0
- 拖拽发送：`file://` URI、纯路径文本、`gnome-copied-files` 三种来源均可进入发送列表

**x86_64（aarch64 主机交叉构建，静态校验）**

- 全包 ELF 最高 glibc 需求：**2.28**（`libdartjni.so` 已处理到 2.3.2）
- Rust 核心的 124 个未定义符号逐个比对 glibc 2.28 的 x86_64 库，全部存在
- 导出符号与官方 x86 包一致（47 个 Dart FFI 接口，无缺漏）
- 启动器 / dartjni 无残留 `GLIBC_2.34` 记录
- ⚠️ 本机是 aarch64 且无 qemu，x86 包**未做真机运行验证**，请在 x86 UOS 上实测；
  若有问题请附 `localsend_app 2>&1 | head -50` 提 issue

## 自己重建一份

### aarch64（原生）

```bash
# 1. 拿源码
curl -L -o localsend-src.tar.gz https://github.com/localsend/localsend/archive/refs/tags/v1.18.2.tar.gz
tar xzf localsend-src.tar.gz && cd localsend-1.18.2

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

# 4. 编译 Rust 核心 + 打包
cargo build --release -p rust_lib_localsend_app
dpkg-deb -x LocalSend-1.18.2-linux-arm-64.deb root
dpkg-deb -e LocalSend-1.18.2-linux-arm-64.deb DEBIAN_orig
VERSION=1.18.2+64.uos3arm bash build_deb.sh \
  target/release/librust_lib_localsend_app.so \
  LocalSend-1.18.2-linux-aarch64-uos-glibc228-v3-for-UOS-ARM64.deb
```

两个脚本都支持 `PKGNAME`（默认 `org.localsend`）和 `APPTITLE`（菜单显示名）环境变量覆盖，
例如改成 `APPTITLE="LocalSend for UOS (ARM64)"`。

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

# 4. 编译 + 打包（脚本里含版本标签修补与拖拽插件交叉编译）
bash build_deb_x86.sh
```

`build_deb_x86.sh` 里的路径默认 `/home/uos/localsend-x86`；设 `SKIP_RUST=1` 可跳过
Rust 编译只用现成 `.so` 重打包。aarch64 的 `build_deb.sh` 默认 `/home/uos/localsend-build`，
可用 `BUILD_DIR` 覆盖。

### 几个踩过的坑

- **`/tmp` 太小**：本机 `/tmp` 只有 10MB，`dpkg-deb` 压缩会失败，两个脚本都把 `TMPDIR` 指到了构建目录。
- **别直接 `rm -rf` 重建目录**：脚本用幂等覆盖（`mkdir + cp -a`）；强杀 `rustup` 会清空已装 toolchain。
- **交叉 gcc 找不到 `libgcc_s.so.1`**：`libc6-amd64-cross` 不含它，需从目标架构的 `libgcc-s1` 里补进 sysroot。
- **交叉 binutils 起不来**：`ar/as/ld` 依赖主机侧 `libbfd-*.so`，要设 `LD_LIBRARY_PATH` 到工具链自己的 lib 目录（脚本已做包装）。
- **`gettid` 在 glibc 2.28 不存在**：交叉编译后它是**弱**引用且无版本需求，运行时解析为空时自动回退 `syscall`，安全。

## 已知问题

- **x86_64 包未经真机验证**：本机构建环境是 aarch64 且无 qemu-user，只做了静态校验（glibc 版本、符号完整性、导出接口一致性）。
- 软件渲染靠 CPU 绘制：静态 UI 完全够用；想试硬件渲染可 `FLUTTER_LINUX_RENDERER=opengl localsend_app`。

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

## 拖拽文件没反应？（v3 修复，两个架构均已含）

部分应用（微信、WPS、部分桌面/网页拖拽等）拖出文件时**不提供标准的
`text/uri-list`**，只给 `text/plain` 或私有类型；上游 `desktop_drop` 插件
只认 `STRING` + uri-list，于是静默拒绝——表现就是"拖进去什么都不显示"。

v3 起替换为兼容增强版插件（`desktop_drop_tolerant.c`，纯 C 自含声明，
无需 GTK 开发头文件即可重编译，因此 x86 版也能直接交叉编译）：

- 追加接受 `text/plain`、`UTF8_STRING`、`TEXT`、`COMPOUND_TEXT`、
  `x-special/gnome-copied-files`、`application/x-kde4-urilist`、`text/x-moz-url`
- 自动剥离 `gnome-copied-files` 首行的 copy/cut 动作标记
- 设 `DESKTOP_DROP_DEBUG=1` 启动可在 stderr 看到每次拖拽实际收到的
  目标类型和数据，便于继续排查
