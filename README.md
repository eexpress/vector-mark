# Vector Mark

<p align="center">🇨🇳 🇬🇧 🇫🇷 🇩🇪 🇯🇵 🇰🇷 <a href="https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark-0.4.0-1.fc45.x86_64.rpm"><img src="https://img.shields.io/badge/RPM-Fedora%2045-blue" alt="RPM Fedora 45"></a> <a href="https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark_0.4.0-1_amd64.deb"><img src="https://img.shields.io/badge/DEB-Ubuntu%2026.10-E95420?logo=ubuntu&logoColor=white" alt="DEB Ubuntu 26.10"></a></p>

一个用 **Vala + GTK4 + Cairo** 写的轻量矢量标注工具：打开截图，加上矩形、椭圆、直线、箭头、文字、序号和马赛克，导出干净的 PNG。

它是照着 **Shutter** 的标注手感做的——那个我从 2009 年一直用到今天的截图工具。

![Vector Mark 主界面](vector-mark.png)

> 界面截图：左侧工具栏、中间画布、右侧属性栏。工程名 `vector-mark.png`，1920×1200。
> 操作录屏见 [`vector-mark.mp4`](vector-mark.mp4)。

---

## 为什么写这个

Shutter 大概是 Linux 桌面上最顺手的一款截图工具。它 2008 年以 GScrot 之名起步，2009 年改名为 Shutter，Perl + GTK2 写成，把"截图"和"标注"放进同一个窗口：框选、箭头、文字、序号、高亮、马赛克，一气呵成。十几年里，写文档、报 bug、发教程，第一步永远是按一下 Shutter 的快捷键。

后来 GTK2 退役、Wayland 接管桌面，Shutter 的维护也慢了下来。它在我机器上越来越难跑顺，而替代品要么是 Electron 套壳，要么只截图不标注，要么标注完导出的图糊成一片。

于是有了 Vector Mark：把 Shutter 里我最常用的那部分——**打开一张图，用矢量图元把要说的东西说清楚，导出**——用 GTK4 原生重写一遍。图形是矢量对象而不是画上去的像素，所以缩放不糊、位置可改、工程能存下来下次接着改。

这不是要取代 Shutter，更像是一次怀念：把用了十几年的肌肉记忆，搬到一个还能跑很多年的工具箱里。

---

## 现在能做什么

| 功能 | 状态 |
| --- | --- |
| 打开图片（PNG/JPEG/WebP 等所有 GdkPixbuf 支持的格式） | ✅ |
| 矩形、椭圆、直线、箭头、文字、序号（❶–❾）、马赛克、导入 SVG | ✅ |
| 选中、拖动、删除、Esc 取消草稿 | ✅ |
| 描边色 / 填充色（带 Alpha、可调不透明度） | ✅ |
| 线宽 | ✅ |
| 图形阴影（偏移 X/Y + 模糊） | ✅ |
| 字体选择（沿用系统界面字体，找不到时回退 Noto Sans CJK） | ✅ |
| 画布缩放、平移、适应窗口 | ✅ |
| 按原图分辨率导出 PNG | ✅ |
| 工程保存 / 打开（`.vmark`） | ✅ |
| 命令行直接打开文件 | ✅ |
| 界面语言：中文 / English / Français / Deutsch / 日本語 / 한국어（gettext） | ✅ |
| 截图捕获（全屏/窗口/区域） | ❌ 目前只做标注，截图交给系统 |
| 撤销 / 重做 | ✅ 标题栏按钮或快捷键，最多 100 步 |
| 马赛克 | ✅ 从底图采样打马赛克，颗粒大小 2–50 px 可调 |
| 高亮、模糊 | ❌ 尚未实现 |
| 上传图床、插件 | ❌ 不打算做 |

## 操作方式

| 操作 | 方式 |
| --- | --- |
| 选择工具 | 左侧工具栏，或点击图形 |
| 移动图形 | 用「选择」工具拖动 |
| 调整大小 | 选中非文字图形后，拖动虚框手柄（矩形/椭圆/马赛克 8 个方柄；直线/箭头 2 个端点圆柄）；文字与序号不支持 |
| 导入 SVG | 标题栏「导出 PNG」左侧按钮导入（命令行传 `.svg` 也可）；选中后拖四角手柄等比缩放、拖上方圆点按 15° 步进旋转；仅显示 SVG 自身视口内内容；不纳入撤销/重做，选中后 Delete 直接删除；随 `.vmark` 工程保存 |
| 马赛克工具 | 点击左侧棋盘格图标后框选区域，松手立即切回「选择」并保持选中；选中后可在右侧「颗粒大小」滑块（2–50 px，步进 1，默认 12）调整颗粒；马赛克对选框下方的合成画面（底图及其下方的图形/文字）低分辨率栅格化、默认无阴影，可随 `.vmark` 保存并导出到 PNG |
| 撤销 / 重做 | 标题栏撤销/重做按钮，或 `Ctrl+Z` 撤销、`Ctrl+Shift+Z` / `Ctrl+Y` 重做；覆盖对象放置、删除、拖动、手柄缩放以及线宽/圆角/颗粒/颜色/阴影/文字等属性修改（连续拖动滑块或输入文字合并为一步，最多 100 步）；打开新图片或工程时清空历史 |
| 序号工具 | 在文字工具下方点击「❶」图标后单击画布放置一个序号并立即切回「选择」，自动从 ❶ 递增到 ❾（最多 9 个）；中间删除某序号后优先补最小缺号；字体、描边色与阴影继承文字样式，线宽不可改 |
| 完成放置自动切换 | 矩形/椭圆/直线/箭头/文字/序号/马赛克完成一次放置后都立即切回「选择」工具并保持新对象选中 |
| 选中的保持与取消 | 默认选择工具；放置完成后自动回到「选择」并保持新对象选中，可直接调手柄缩放；此时点击左侧其它绘制/文字/序号工具会取消选中（隐藏虚框与调整手柄）；滚轮缩放、点击缩放按钮、拖手柄或点「选择」本身均保留选中；点击画布空白区域或删除对象也会取消 |
| 方框圆角 | 选中矩形后拖动右侧「圆角」滑块（0–9 档，步进 1，默认档位 2；内部圆角半径 = 档位 × 10，即 0–90 像素，0 为直角），边框与阴影同步变圆角并随工程保存 |
| 右侧属性栏 | 标签与控件左右并列排列；填充色与描边色按钮外框同宽对齐，线宽、圆角、阴影 X/Y 和模糊统一使用滑块调节，所有滑块步进均为 1 |
| 删除 | `Delete` / `BackSpace` |
| 取消未完成的草稿 | `Esc`（保留已有选中；点空白区域才取消选中） |
| 未保存退出提示 | 新增/移动/手柄缩放/删除对象、改文字与颜色/线宽/圆角/阴影/字体后未保存工程，标题栏会出现 `*`；关闭窗口或 `Ctrl+Q` 时弹出 GTK4 标准 `AlertDialog`（「取消 / 不保存 / 保存」三按钮，Enter 默认保存、Esc 取消退出）。选「保存」后已有路径直接写回并退出，无路径则弹保存对话框，保存失败或取消保存则留在窗口。`Ctrl+S` 保存工程；刚打开图片或工程未做任何修改时退出不弹提示 |
| 放大 / 缩小 | 滚轮，或 `Ctrl` + `+` / `-` |
| 恢复 100% | `Ctrl` + `0`，或工具栏按钮 |
| 适应窗口 | 左侧缩放区的按钮 |
| 平移画布 | 按住鼠标中键拖动 |
| 文字编辑 | 选中文字框后在右侧输入，或双击画布上的文字；文字与序号的线宽均不可修改 |

## 多语言

界面文案全部走 gettext：源码里的中文就是 msgid，其他语言的译文放在 `po/`。
目前带 6 种语言：简体中文、英语、法语、德语、日语、韩语。

| 语言 | 文件 | 说明 |
| --- | --- | --- |
| 简体中文 | `po/zh_CN.po` | 与 msgid 一致，作为基准 |
| English | `po/en.po` | |
| Français | `po/fr.po` | |
| Deutsch | `po/de.po` | |
| 日本語 | `po/ja.po` | |
| 한국어 | `po/ko.po` | |

界面语言跟随系统 locale，临时切换可以直接看效果：

```bash
LANG=de_DE.UTF-8 ./builddir/vector-mark 图片.png
LANG=ja_JP.UTF-8 ./builddir/vector-mark 图片.png
```

程序按下面的顺序找翻译目录，命中第一个含有当前语言 `.mo` 的就用：

1. 环境变量 `VECTOR_MARK_LOCALEDIR`
2. 安装前缀里的 `share/locale`（RPM 装完就是 `/usr/share/locale`）
3. **可执行文件旁边的 `po/`**——所以直接在 `builddir` 里跑也有译文，不必先安装
4. `<bindir>/../share/locale`

注意程序是单实例的（`Gtk.Application`）：已经开着窗口时再执行一次带 `LANG=` 的命令只会把旧窗口提到前面，
语言不会变。换语言前先关掉现有窗口。

编译时会自动把 `.po` 编成 `.mo`（前缀跟 `--prefix` 走，RPM 里就是 `/usr/share/locale`）：

```bash
meson compile -C builddir vector-mark-gmo   # 只生成 .mo
ninja -C builddir vector-mark-pot           # 源码里 tr() 有新增文案时更新 po/vector-mark.pot
ninja -C builddir vector-mark-update-po     # 把 pot 合并进各语言 .po
sudo ninja -C builddir install              # 安装 .mo 到 <prefix>/share/locale/<lang>/LC_MESSAGES/
```

加一门新语言：写一个 `po/xx.po`（没有译文时 `msginit -i po/vector-mark.pot -o po/xx.po -l xx`），
再把语言代号追加到 `po/LINGUAS`，重新 `meson setup --reconfigure builddir` 即可。

## 工程文件

保存为 `.vmark`，本质是 GLib `KeyFile` 文本格式，可以直接用编辑器打开看：

```ini
[project]
version=1

[background]
path=/home/user/图片/截图/示例.png
width=1920
height=1200

[item-0]
type=rect
x=630
y=400
w=176
h=176
stroke=rgb(229,57,53)
fill=rgba(30,136,229,0.200)
line_width=5
shadow=true
...
```

背景图只记录路径，不内嵌，所以移动工程时记得把原图一起带走。

---

## 构建

Fedora 上的依赖：

```bash
sudo dnf install vala meson ninja-build gcc gettext \
    gtk4-devel cairo-devel gdk-pixbuf2-devel pango-devel
```

编译与本地安装：

```bash
meson setup builddir --prefix=/usr
ninja -C builddir
sudo ninja -C builddir install
```

只想跑一下不安装：

```bash
./builddir/vector-mark 图片.png
```

## 安装 RPM（本机手动打包）

仓库里的 `vector-mark.spec` 可用于本机打包（正式发布的 RPM 由 GitHub Actions 构建，见下方「下载」）：

```bash
sudo dnf install rpm-build rpmdevtools desktop-file-utils xorg-x11-server-Xvfb
rpmdev-setuptree
git archive --format=tar.gz --prefix=vector-mark-0.4.0/ \
    -o ~/rpmbuild/SOURCES/vector-mark-0.4.0.tar.gz HEAD
cp vector-mark.spec ~/rpmbuild/SPECS/
rpmbuild -ba ~/rpmbuild/SPECS/vector-mark.spec
```

产物在 `~/rpmbuild/RPMS/x86_64/`，安装：

```bash
sudo dnf install ~/rpmbuild/RPMS/x86_64/vector-mark-0.4.0-1.*.rpm
```

安装后应用菜单里会出现 **Vector Mark**，也可以直接命令行运行 `vector-mark`。

## 安装 DEB（Ubuntu，本机手动打包）

`debian/` 打包配置面向 **Ubuntu 26.10（Stonking Stingray）amd64**。正式发布的 DEB 同样由 CI 构建并上传到 Releases；本机从源码打包：

```bash
sudo apt install debhelper-compat build-essential meson ninja-build valac pkgconf gettext xvfb \
    libgtk-4-dev libcairo2-dev libgdk-pixbuf-2.0-dev libpango1.0-dev
dpkg-buildpackage -us -uc -b
sudo apt install ../vector-mark_0.4.0-1_amd64.deb
```

`debian/rules` 会自动在 `xvfb-run` 下执行测试，因此无图形桌面的服务器或容器也能构建。

> Ubuntu 26.10 的 DEB 链接 26.10 的 glibc / GTK4；Ubuntu 26.04 LTS 等旧版本建议在对应系统里按上面的命令重新打包。

## 下载（GitHub Releases 自动发布）

两种安装包都由 GitHub Actions 在官方发行版容器内构建、测试并上传到 Releases，不再使用仓库里的本地 RPM/DEB：

- [最新 Release](https://github.com/eexpress/vector-mark/releases/latest)：在页面附件中下载
- 一条命令安装 Fedora 45 RPM：

  ```bash
  sudo dnf install https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark-0.4.0-1.fc45.x86_64.rpm
  ```

- 一条命令安装 Ubuntu 26.10 DEB：

  ```bash
  wget https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark_0.4.0-1_amd64.deb
  sudo apt install ./vector-mark_0.4.0-1_amd64.deb
  ```

- 每个 Release 同时附带 `SHA256SUMS`，可执行 `sha256sum -c SHA256SUMS` 校验下载文件。

## CI 自动发布机制

工作流文件：`.github/workflows/release.yml`；版本与 Release 说明校验脚本：`.github/scripts/prepare_release.py`。

发布一个新版本的标准流程：

1. 修改代码并完成测试，同步更新以下文件中的版本号与描述：
   - `meson.build` 的 `version`（例如 `0.4.0`）
   - `vector-mark.spec` 的 `Version`（新 tag 首次发布保持 `Release: 1`）
   - `debian/changelog` 首行（例如 `0.4.0-1`）
   - `vector-mark.metainfo.xml` 的 `<release>`
   - `CHANGELOG.md` 对应小节：`## [0.4.0] - YYYY-MM-DD`（这段正文会直接进入 GitHub Release 说明）
2. 提交并推送 `main`，创建带说明的**注解标签**（workflow 会拒绝 lightweight tag）：

   ```bash
   git tag -a v0.4.0 \
     -m "Vector Mark 0.4.0" \
     -m "新增马赛克工具与撤销/重做；正式安装包改由 GitHub Actions 构建发布。详见 CHANGELOG.md。"
   git push origin main
   git push origin v0.4.0
   ```

3. 推送标签后无需人工干预：
   - `verify` 拉取标签并检查 tag 为 `vX.Y.Z` 注解标签、各元数据版本一致，从 `CHANGELOG.md` 提取对应版本小节。
   - `build-rpm` 在 `fedora:45` 容器内用 `rpmbuild -ba` 构建 RPM，`%check` 在 Xvfb 下运行自测。
   - `build-deb` 在 `ubuntu:26.10` 容器内用 `dpkg-buildpackage` 构建 DEB，`dh_auto_test` 在 Xvfb 下运行。
   - 两个构建都成功后，`release` 汇总 RPM、DEB 与 `SHA256SUMS`，自动创建 GitHub Release，标题为 `Vector Mark X.Y.Z`，正文为 CHANGELOG 小节加安装命令。
   - 如果 Release 已存在（例如手动重新运行工作流），会更新说明并用同名构件覆盖上传，不生成重复 Release。
4. 也可在 GitHub 网页 **Actions → Release → Run workflow** 输入一个已经存在的注解标签手动触发/重试发布。

---

## 技术栈

- Vala 0.56 / GTK 4.24 / Cairo / Pango / GdkPixbuf
- 渲染全部走 Cairo：图形是对象，导出时按文档原始尺寸重绘，不依赖屏幕分辨率
- 阴影用离屏 A8 蒙版 + 两次 box blur 近似高斯，避免大半径时卡顿
- 界面文案走 gettext（`tr()` 包装，`po/` 六种语言），构建时编译成 `.mo`
- 许可证：GPL-3.0（与 Shutter 相同）

## 致谢

感谢 Shutter 的作者 Mario Kemper 和十几年来所有维护者。一个 GTK2 时代的 Perl 程序，把"截图之后顺手标注"这件事定义得如此自然，以至于十七年后的今天，我还在照它的样子写代码。
