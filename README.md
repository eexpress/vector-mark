# Vector Mark

<p align="center">🇨🇳 🇬🇧 🇫🇷 🇩🇪 🇯🇵 🇰🇷 <a href="https://github.com/eexpress/vector-mark/releases/latest"><img src="https://img.shields.io/badge/RPM-Fedora%2045-blue" alt="RPM Fedora 45"></a> <a href="./vector-mark_0.3.0-1_amd64.deb"><img src="https://img.shields.io/badge/DEB-Ubuntu%2026.10-E95420?logo=ubuntu&logoColor=white" alt="DEB Ubuntu 26.10"></a></p>

一个用 **Vala + GTK4 + Cairo** 写的轻量矢量标注工具：打开截图，加上矩形、椭圆、直线、箭头和文字，导出干净的 PNG。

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
| 矩形、椭圆、直线、箭头、文字、序号（❶–❾） | ✅ |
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
| 撤销 / 重做 | ❌ 尚未实现 |
| 高亮、马赛克、模糊 | ❌ 尚未实现 |
| 上传图床、插件 | ❌ 不打算做 |

## 操作方式

| 操作 | 方式 |
| --- | --- |
| 选择工具 | 左侧工具栏，或点击图形 |
| 移动图形 | 用「选择」工具拖动 |
| 调整大小 | 选中非文字图形后，拖动虚框手柄（矩形/椭圆 8 个方柄；直线/箭头 2 个端点圆柄）；文字与序号不支持 |
| 序号工具 | 在文字工具下方点击「❶」图标后单击画布放置一个序号并立即切回「选择」，自动从 ❶ 递增到 ❾（最多 9 个）；中间删除某序号后优先补最小缺号；字体、描边色与阴影继承文字样式，线宽不可改 |
| 完成放置自动切换 | 矩形/椭圆/直线/箭头/文字/序号完成一次放置后都立即切回「选择」工具并保持新对象选中 |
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

## 安装 RPM

仓库里附带了 spec，打包：

```bash
sudo dnf install rpm-build rpmdevtools desktop-file-utils
rpmdev-setuptree
tar czf ~/rpmbuild/SOURCES/vector-mark-0.3.0.tar.gz \
    --exclude=builddir --exclude=.git --exclude='*.rpm' \
    --transform 's,^,vector-mark-0.3.0/,' *
rpmbuild -ba vector-mark.spec
```

产物在 `~/rpmbuild/RPMS/x86_64/`，安装：

```bash
sudo dnf install ~/rpmbuild/RPMS/x86_64/vector-mark-0.3.0-1.*.rpm
```

安装后应用菜单里会出现 **Vector Mark**，也可以直接命令行运行 `vector-mark`。

## 安装 DEB（Ubuntu）

仓库附带 `debian/` 打包配置，已在 **Ubuntu 26.10（Stonking Stingray）amd64** 环境中构建验证。
预编译包放在仓库根目录（`vector-mark_0.3.0-1_amd64.deb`），直接安装：

```bash
sudo apt install ./vector-mark_0.3.0-1_amd64.deb
```

从源码重新打包：

```bash
sudo apt install debhelper-compat build-essential meson valac pkgconf gettext \
    libgtk-4-dev libcairo2-dev libgdk-pixbuf-2.0-dev libpango1.0-dev
dpkg-buildpackage -us -uc -b
sudo apt install ../vector-mark_0.3.0-1_amd64.deb
```

> 该预编译包链接 Ubuntu 26.10 的 glibc / GTK4，面向 26.10；Ubuntu 26.04 LTS 等旧版本建议在对应系统里按上面的命令重新打包。

## 下载

最新 RPM 在 [Releases](https://github.com/eexpress/vector-mark/releases/latest) 页，仓库根目录也放了一份同名的预编译包。一条命令装好：

```bash
sudo dnf install https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark-0.3.0-1.fc45.x86_64.rpm
```

目前预编译 RPM（Fedora 45 x86_64）已发布到 Releases；预编译 DEB（Ubuntu 26.10 amd64）位于仓库根目录，其他发行版或 Ubuntu 版本请按上面的方式从源码编译。

---

## 技术栈

- Vala 0.56 / GTK 4.24 / Cairo / Pango / GdkPixbuf
- 渲染全部走 Cairo：图形是对象，导出时按文档原始尺寸重绘，不依赖屏幕分辨率
- 阴影用离屏 A8 蒙版 + 两次 box blur 近似高斯，避免大半径时卡顿
- 界面文案走 gettext（`tr()` 包装，`po/` 六种语言），构建时编译成 `.mo`
- 许可证：GPL-3.0（与 Shutter 相同）

## 致谢

感谢 Shutter 的作者 Mario Kemper 和十几年来所有维护者。一个 GTK2 时代的 Perl 程序，把"截图之后顺手标注"这件事定义得如此自然，以至于十七年后的今天，我还在照它的样子写代码。
