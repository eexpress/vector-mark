%define debug_package %{nil}

Name:           vector-mark
Version:        0.4.1
Release:        1%{?dist}
Summary:        GTK4 vector annotation tool for screenshots, inspired by Shutter

License:        GPL-3.0-only
URL:            https://github.com/eexpress/vector-mark
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  ninja-build
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(cairo)
BuildRequires:  pkgconfig(gdk-pixbuf-2.0)
BuildRequires:  pkgconfig(pango)
BuildRequires:  pkgconfig(pangocairo)
BuildRequires:  desktop-file-utils
BuildRequires:  gettext
BuildRequires:  xorg-x11-server-Xvfb
BuildRequires:  librsvg2

Requires:       gtk4
Requires:       adwaita-icon-theme
Requires:       librsvg2

%description
Vector Mark 是一个用 Vala + GTK4 + Cairo 写的轻量矢量标注工具：
打开截图，在图上画矩形、椭圆、直线、箭头、文字和马赛克，按原图分辨率导出 PNG。

它的操作方式参照 2009 年起流行的截图工具 Shutter——把“打开一张图、
用矢量图元把要说的东西标出来、导出”压缩在同一个窗口里。图形以矢量对象
保存，可以随时移动修改，也能存成 .vmark 工程下次继续编辑。

%prep
%autosetup

%build
%meson
%meson_build

%install
%meson_install
%find_lang %{name}

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/vector-mark.desktop
if command -v xvfb-run >/dev/null 2>&1; then
    xvfb-run -a %{buildroot}%{_bindir}/vector-mark --self-test
else
    %{buildroot}%{_bindir}/vector-mark --self-test
fi

%files -f %{name}.lang
%license LICENSE
%doc README.md vector-mark.png
%{_bindir}/vector-mark
%{_datadir}/applications/vector-mark.desktop
%{_datadir}/icons/hicolor/scalable/apps/vector-mark.svg
%{_datadir}/metainfo/vector-mark.metainfo.xml
%{_datadir}/mime/packages/vector-mark-mime.xml

%changelog
* Tue Dec 29 2026 eexpress <eexpress@users.noreply.github.com> - 0.4.1-1
- Compact .vmark files: name groups by item id and write only shape-relevant non-default properties while loading legacy files
- Support dropping images to replace the background without moving existing annotations, and dropping SVG files to import them
- Show a bold Vector Mark title above the current background path with ~ home abbreviation, centered in the header bar
- Extend self-tests for compact serialization, legacy loading, background replacement, drag-and-drop handling, and subtitle text

* Tue Dec 29 2026 eexpress <eexpress@users.noreply.github.com> - 0.4.0-1
- Add SVG import button next to Export PNG; import by dragging corners with locked aspect ratio and rotating in 15-degree steps
- Exclude SVG imports, moves, scaling, rotation and deletion from undo/redo; clip rendering to SVG viewport bounds
- Render SVG safely offscreen to avoid librsvg rotated-CTM compositing crash; remove status bar and print messages to stdout with "====> " prefix
- Add six-language translations for SVG strings; require librsvg2 at runtime

* Sun Dec 27 2026 eexpress <eexpress@users.noreply.github.com> - 0.3.1-1
- Release packages are built in CI on version tags and published to GitHub Releases
- Run self-tests under Xvfb for headless RPM and Debian builds

* Sun Dec 27 2026 eexpress <eexpress@users.noreply.github.com> - 0.3.0-3
- Fix mosaic empty-looking regions: rasterize composited background and underlying items directly into the low-res block grid

* Sun Dec 27 2026 eexpress <eexpress@users.noreply.github.com> - 0.3.0-2
- Add mosaic tool with adjustable pixel block size (2-50 px), resize handles and .vmark persistence
- Add header Undo/Redo buttons with Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y shortcuts
- Cover placement, delete, move, resize and property edits with coalesced history snapshots (max 100 steps)
- Add six-language translations for new UI strings and built-in core self-test (--self-test)

* Fri Dec 25 2026 eexpress <eexpress@users.noreply.github.com> - 0.3.0-1
- Add gettext i18n: Simplified Chinese, English, French, German, Japanese and Korean
- Translate all UI strings (toolbar, property panel, status messages, dialogs, file filters)
- Install compiled .mo files under %{_datadir}/locale and bind the domain at startup

* Fri Dec 25 2026 eexpress <eexpress@users.noreply.github.com> - 0.2.0-1
- Add auto-increment sequence marker tool and non-text shape resize handles
- Auto-switch to select tool after placing any item; keep selection across tool switches
- Add rounded-corner slider for rectangles and compact inline property rows
- Align color buttons to equal outer width; use sliders for line width and shadow offsets/blur
- Snap all sliders to step 1; corner slider uses 0-9 steps (default 2) mapped to 0-90 px radius
- Prompt with GTK4 AlertDialog for unsaved changes on close (Save / Discard / Cancel, Ctrl+S / Ctrl+Q)
- Register application/x-vmark MIME type and .vmark file association in desktop entry

* Wed Dec 23 2026 eexpress <eexpress@users.noreply.github.com> - 0.1.0-1
- Initial package
