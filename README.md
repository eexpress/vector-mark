# Vector Mark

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
| 矩形、椭圆、直线、箭头、文字 | ✅ |
| 选中、拖动、删除、Esc 取消 | ✅ |
| 描边色 / 填充色（带 Alpha、可调不透明度） | ✅ |
| 线宽 | ✅ |
| 图形阴影（偏移 X/Y + 模糊） | ✅ |
| 字体选择（沿用系统界面字体，找不到时回退 Noto Sans CJK） | ✅ |
| 画布缩放、平移、适应窗口 | ✅ |
| 按原图分辨率导出 PNG | ✅ |
| 工程保存 / 打开（`.vmark`） | ✅ |
| 命令行直接打开文件 | ✅ |
| 截图捕获（全屏/窗口/区域） | ❌ 目前只做标注，截图交给系统 |
| 撤销 / 重做 | ❌ 尚未实现 |
| 高亮、马赛克、模糊、序号气泡 | ❌ 尚未实现 |
| 上传图床、插件 | ❌ 不打算做 |

## 操作方式

| 操作 | 方式 |
| --- | --- |
| 选择工具 | 左侧工具栏，或点击图形 |
| 移动图形 | 用「选择」工具拖动 |
| 删除 | `Delete` / `BackSpace` |
| 取消当前绘制、取消选择 | `Esc` |
| 放大 / 缩小 | 滚轮，或 `Ctrl` + `+` / `-` |
| 恢复 100% | `Ctrl` + `0`，或工具栏按钮 |
| 适应窗口 | 左侧缩放区的按钮 |
| 平移画布 | 按住鼠标中键拖动 |
| 文字编辑 | 选中文字框后在右侧输入，或双击画布上的文字 |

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
sudo dnf install vala meson ninja-build gcc \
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
tar czf ~/rpmbuild/SOURCES/vector-mark-0.1.0.tar.gz \
    --exclude=builddir --exclude=.git --exclude='*.rpm' \
    --transform 's,^,vector-mark-0.1.0/,' *
rpmbuild -ba vector-mark.spec
```

产物在 `~/rpmbuild/RPMS/x86_64/`，安装：

```bash
sudo dnf install ~/rpmbuild/RPMS/x86_64/vector-mark-0.1.0-1.*.rpm
```

安装后应用菜单里会出现 **Vector Mark**，也可以直接命令行运行 `vector-mark`。

## 下载

最新 RPM 在 [Releases](https://github.com/eexpress/vector-mark/releases/latest) 页，仓库根目录也放了一份同名的预编译包。一条命令装好：

```bash
sudo dnf install https://github.com/eexpress/vector-mark/releases/latest/download/vector-mark-0.1.0-1.fc45.x86_64.rpm
```

目前只打包了 Fedora 45 x86_64 的 RPM；其他发行版请按上面的方式从源码编译。

---

## 技术栈

- Vala 0.56 / GTK 4.24 / Cairo / Pango / GdkPixbuf
- 渲染全部走 Cairo：图形是对象，导出时按文档原始尺寸重绘，不依赖屏幕分辨率
- 阴影用离屏 A8 蒙版 + 两次 box blur 近似高斯，避免大半径时卡顿
- 许可证：GPL-3.0（与 Shutter 相同）

## 致谢

感谢 Shutter 的作者 Mario Kemper 和十几年来所有维护者。一个 GTK2 时代的 Perl 程序，把"截图之后顺手标注"这件事定义得如此自然，以至于十七年后的今天，我还在照它的样子写代码。
