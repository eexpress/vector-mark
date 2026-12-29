// Vector Mark: GTK4 + Vala 矢量标注原型（第一阶段）
// 支持：打开图片、矩形/椭圆/直线/箭头/文字、选择移动、删除、属性调整、PNG 导出、工程保存/打开。
using Gtk;
using Cairo;
using Gdk;
using Pango;

[CCode (cname = "vm_svg_load_base64")]
private extern void* c_svg_load_base64(string b64, out double out_w, out double out_h, out string err_out);
[CCode (cname = "vm_svg_render")]
private extern int c_svg_render(Cairo.Context cr, void* handle, double natural_w, double natural_h, double target_w, double target_h);
[CCode (cname = "vm_svg_ref")]
private extern void* c_svg_ref(void* handle);
[CCode (cname = "vm_svg_unref")]
private extern void c_svg_unref(void* handle);

public errordomain SvgLoadError {
    FAILED
}

public enum Tool {
    SELECT,
    RECT,
    ELLIPSE,
    LINE,
    ARROW,
    TEXT,
    NUMBER,
    MOSAIC,
}

// Pango 只认可真实字体族，“Sans/Serif/Monospace”这类只是 fontconfig 的虚拟别名，
// 传给字体对话框时会出现“找不到字体”的空白状态，所以统一换成系统里真实存在的字体族。
const int DEFAULT_FONT_SIZE = 32;
const double SHADOW_MAX_OFFSET = 5;
const double SHADOW_MAX_BLUR = 5;
const double SHADOW_ALPHA = 0.62;

// 界面文案统一走 tr()（gettext）：源码里的中文就是 msgid，其他语言的译文在 po/ 目录，
// 编译后安装为 LOCALEDIR/<lang>/LC_MESSAGES/vector-mark.mo。
// GETTEXT_PACKAGE 与 LOCALEDIR 来自 meson 生成的 config.vala（跟随安装前缀）。
// 函数名不用 _()：Vala 会把它原样输出成 C 函数 _，与 glib 的 _() 宏冲突。
private string tr(string msgid) {
    return GLib.dgettext(VmConfig.GETTEXT_PACKAGE, msgid);
}

// 翻译目录查找顺序：VECTOR_MARK_LOCALEDIR 环境变量 → 安装前缀的 share/locale
// → 可执行文件旁边的 po/（meson builddir 就是这种布局）→ <bindir>/../share/locale。
// 这样 ./builddir/vector-mark 没安装也能读到译文，装好的系统仍走 LOCALEDIR。
private string find_localedir() {
    var dirs = new GenericArray<string>();
    var env = Environment.get_variable("VECTOR_MARK_LOCALEDIR");
    if (env != null && env != "") dirs.add(env);
    dirs.add(VmConfig.LOCALEDIR);

    string exe = "";
    try {
        exe = FileUtils.read_link("/proc/self/exe");
    } catch (Error e) {
        exe = "";
    }
    if (exe != "" && exe.has_prefix("/")) {
        var bindir = GLib.Path.get_dirname(exe);
        dirs.add(GLib.Path.build_filename(bindir, "po"));
        dirs.add(GLib.Path.build_filename(GLib.Path.get_dirname(bindir), "share", "locale"));
    }

    foreach (var dir in dirs) {
        foreach (var name in Intl.get_language_names()) {
            var lang = name;
            int cut = lang.index_of_char('.');
            if (cut > 0) lang = lang.substring(0, cut);
            cut = lang.index_of_char('@');
            if (cut > 0) lang = lang.substring(0, cut);
            var mo = GLib.Path.build_filename(dir, lang, "LC_MESSAGES",
                                              VmConfig.GETTEXT_PACKAGE + ".mo");
            if (FileUtils.test(mo, FileTest.IS_REGULAR)) return dir;
        }
    }

    return VmConfig.LOCALEDIR;
}

private bool is_generic_family(string? family) {
    if (family == null) return true;
    return family == "Sans" || family == "sans" ||
           family == "Serif" || family == "serif" ||
           family == "Monospace" || family == "monospace" ||
           family == "sans-serif" || family == "serif-sans";
}

private string default_font_desc() {
    // 首选系统设置里的界面字体（gsettings org.gnome.desktop.interface font-name），
    // 族名、字号、粗细一起沿用；只有当它是 Sans/Serif/Monospace 这类虚拟别名时才丢弃。
    var settings = Gtk.Settings.get_default();
    if (settings != null) {
        var name = settings.gtk_font_name;
        if (name != null && name != "" && name.validate()) {
            var fd = FontDescription.from_string(name);
            var f = fd.get_family();
            if (f != null && f != "" && !is_generic_family(f)) {
                fd.set_size(DEFAULT_FONT_SIZE * Pango.SCALE);
                return fd.to_string();
            }
        }
    }

    // 系统字体不可用时退回真实存在的 CJK 黑体，最后才用 Sans。
    var font_map = CairoFontMap.get_default();
    if (font_map != null) {
        var preferred = font_map.get_family("Noto Sans CJK SC");
        if (preferred != null) {
            Pango.FontFace[] faces;
            preferred.list_faces(out faces);
            if (faces.length > 0) return preferred.get_name() + " %d".printf(DEFAULT_FONT_SIZE);
        }
    }

    return "Sans %d".printf(DEFAULT_FONT_SIZE);
}

// 字体描述统一入口：非法 UTF-8 先修复，虚拟族名换真实族名，保留字号与粗细。
private string normalize_font(string? desc) {
    if (desc == null || desc == "") return default_font_desc();
    var text = desc;
    if (!text.validate()) text = text.make_valid();

    var fd = FontDescription.from_string(text);
    if (is_generic_family(fd.get_family())) {
        var sys = FontDescription.from_string(default_font_desc());
        var sys_family = sys.get_family();
        if (sys_family != null && sys_family != "") fd.set_family(sys_family);
        return fd.to_string();
    }
    return text;
}

// 文本统一入口：合法 UTF-8 原样返回；非法时先尝试按 GB18030（Unix 下常见的中文旧编码）转码，
// 失败再替换非法字节。保证任何路径都不会把非法字节交给 pango_layout_set_text。
private string repair_text(string? text) {
    if (text == null) return "";
    if (text.validate()) return text;

    try {
        var converted = GLib.convert(text, -1, "UTF-8", "GB18030");
        if (converted != null && converted != "" && converted.validate()) return converted;
    } catch (GLib.ConvertError e) {
        // 忽略，走兜底
    }

    return text.make_valid();
}

public class MarkItem : Object {
    public static int next_id = 1;

    public string id;
    public string type;
    public double x;
    public double y;
    public double w;
    public double h;
    public double x1;
    public double y1;
    public double x2;
    public double y2;
    public RGBA stroke;
    public RGBA fill;
    public double line_width;
    public double corner_radius = 20; // 默认圆角档位 2（内部半径 20）
    public double block_size = 12; // 马赛克颗粒边长（文档像素）
    public string font_desc;
    public string text;
    public bool selected;
    public bool shadow = false;
    public double shadow_dx = 2;
    public double shadow_dy = 2;
    public double shadow_blur = 2;
    // SVG 专用：svg_data 存 SVG 文件的 base64，rotation 为绕中心旋转角度（度）。
    // svg_handle 是 librsvg 句柄缓存（c_svg_ref/unref 管理引用计数），不直接序列化。
    public string svg_data = "";
    public double svg_natural_w = 100;
    public double svg_natural_h = 100;
    public double rotation = 0;
    private void* svg_handle = null;

    public MarkItem(string type, bool fresh_id = true) {
        this.id = fresh_id ? "item-%d".printf(next_id++) : "clone";
        this.type = type;
        this.stroke = {};
        this.stroke.parse("#e53935");
        this.fill = {};
        this.fill.parse("#1e88e533");
        this.line_width = 5;
        this.font_desc = default_font_desc();
        this.text = "Text";

        // 各类标注默认都带投影（方框/椭圆的阴影落在边框上，见 draw_silhouette）；
        // 马赛克是像素处理区域，SVG 是独立外部图形，默认不带阴影。
        this.shadow = type != "mosaic" && type != "svg";
    }

    ~MarkItem() {
        if (svg_handle != null) {
            c_svg_unref(svg_handle);
            svg_handle = null;
        }
    }

    public void set_svg_base64(string b64) throws Error {
        double nw = 100;
        double nh = 100;
        string err_msg = "";
        void* handle = c_svg_load_base64(b64, out nw, out nh, out err_msg);
        if (handle == null) {
            throw new SvgLoadError.FAILED(err_msg != "" ? err_msg : "无效的 SVG 文件");
        }
        if (svg_handle != null) c_svg_unref(svg_handle);
        svg_handle = handle;
        svg_data = b64;
        svg_natural_w = nw;
        svg_natural_h = nh;
    }

    private bool ensure_svg_handle() {
        if (svg_handle != null) return true;
        if (svg_data == "") return false;
        try {
            set_svg_base64(svg_data);
            return svg_handle != null;
        } catch (Error e) {
            return false;
        }
    }

    public bool is_svg() {
        return type == "svg";
    }

    // 深拷贝标注，供撤销/重做保存快照；对象引用互不共享。
    public MarkItem clone() {
        var item = new MarkItem(type, false);
        item.id = id;
        item.x = x;
        item.y = y;
        item.w = w;
        item.h = h;
        item.x1 = x1;
        item.y1 = y1;
        item.x2 = x2;
        item.y2 = y2;
        item.stroke = stroke;
        item.fill = fill;
        item.line_width = line_width;
        item.corner_radius = corner_radius;
        item.block_size = block_size;
        item.font_desc = font_desc;
        item.text = text;
        item.selected = selected;
        item.shadow = shadow;
        item.shadow_dx = shadow_dx;
        item.shadow_dy = shadow_dy;
        item.shadow_blur = shadow_blur;
        item.svg_data = svg_data;
        item.svg_natural_w = svg_natural_w;
        item.svg_natural_h = svg_natural_h;
        item.rotation = rotation;
        if (svg_handle != null) item.svg_handle = c_svg_ref(svg_handle);
        return item;
    }

    public bool is_line_like() {
        return type == "line" || type == "arrow";
    }

    // 普通文字与自动序号都属于文字类：走 Pango 排版，不可改线宽、不出缩放手柄
    public bool is_text_like() {
        return type == "text" || type == "number";
    }

    public void set_bounds_from_press(double sx, double sy, double cx, double cy) {
        x = sx < cx ? sx : cx;
        y = sy < cy ? sy : cy;
        w = cx - sx;
        if (w < 0) w = -w;
        h = cy - sy;
        if (h < 0) h = -h;
        x1 = sx;
        y1 = sy;
        x2 = cx;
        y2 = cy;
    }

    public void move(double dx, double dy) {
        x += dx;
        y += dy;
        x1 += dx;
        y1 += dy;
        x2 += dx;
        y2 += dy;
    }

    public double[] bounds() {
        if (is_line_like()) {
            return {
                x1 < x2 ? x1 : x2,
                y1 < y2 ? y1 : y2,
                x2 - x1 < 0 ? x1 - x2 : x2 - x1,
                y2 - y1 < 0 ? y1 - y2 : y2 - y1,
            };
        }
        return { x, y, w, h };
    }

    public bool hit_test(double px, double py) {
        if (type == "svg") {
            double cx = x + w / 2.0;
            double cy = y + h / 2.0;
            double a = -rotation * Math.PI / 180.0;
            double dx = px - cx;
            double dy = py - cy;
            double lx = dx * Math.cos(a) - dy * Math.sin(a);
            double ly = dx * Math.sin(a) + dy * Math.cos(a);
            return Math.fabs(lx) <= w / 2.0 + 4 && Math.fabs(ly) <= h / 2.0 + 4;
        }
        if (is_line_like()) {
            return distance_to_segment(px, py, x1, y1, x2, y2) <= line_width / 2.0 + 5;
        }

        var b = bounds();
        double pad = line_width / 2.0 + 4;
        return px >= b[0] - pad && px <= b[0] + b[2] + pad &&
               py >= b[1] - pad && py <= b[1] + b[3] + pad;
    }

    private double distance_to_segment(double px, double py, double ax, double ay, double bx, double by) {
        double vx = bx - ax;
        double vy = by - ay;
        double len2 = vx * vx + vy * vy;
        if (len2 < 0.0001) {
            return Math.sqrt((px - ax) * (px - ax) + (py - ay) * (py - ay));
        }

        double t = ((px - ax) * vx + (py - ay) * vy) / len2;
        if (t < 0) t = 0;
        else if (t > 1) t = 1;
        double qx = ax + t * vx;
        double qy = ay + t * vy;
        return Math.sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy));
    }

    public void measure_text(Widget owner) {
        if (!is_text_like()) return;
        var layout = owner.create_pango_layout(repair_text(text));
        layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
        int tw = 0;
        int th = 0;
        layout.get_size(out tw, out th);
        w = tw / SCALE;
        h = th / SCALE;
    }

    // 阴影：先把图形画成 A8 剪影掩膜，再做分离式盒式模糊（两遍，近似高斯），
    // 最后用半透明黑一次性 mask 到画布上。纯 Cairo，不依赖任何外部进程/脚本。
    public void draw_shadow(Cairo.Context cr, Widget owner) {
        if (!shadow) return;
        // 模糊半径也限制在 SHADOW_MAX_BLUR 以内（旧工程里存过更大值时一并夹紧）
        double blur = Math.fmax(0.0, Math.fmin(SHADOW_MAX_BLUR, shadow_blur));
        if (Math.fabs(shadow_dx) < 0.01 && Math.fabs(shadow_dy) < 0.01 && blur < 0.5) return;

        double bx, by, bw, bh;
        if (!silhouette_bounds(owner, out bx, out by, out bw, out bh)) return;

        double pad = blur + 2;
        bx -= pad;
        by -= pad;
        bw += pad * 2;
        bh += pad * 2;

        int iw = (int)Math.ceil(bw);
        int ih = (int)Math.ceil(bh);
        if (iw <= 0 || ih <= 0 || iw > 8192 || ih > 8192) return;

        var mask = new Cairo.ImageSurface(Cairo.Format.A8, iw, ih);
        var mc = new Cairo.Context(mask);
        mc.set_source_rgba(1, 1, 1, 1);
        mc.set_line_join(LineJoin.ROUND);
        mc.translate(-bx, -by);
        draw_silhouette(mc, owner);
        mask.flush();
        if (blur >= 0.5) blur_a8(mask, (int)Math.round(blur * 0.75));

        cr.save();
        cr.translate(shadow_dx, shadow_dy);
        cr.set_source_rgba(0, 0, 0, SHADOW_ALPHA);
        cr.mask_surface(mask, bx, by);
        cr.restore();
    }

    // 图形在文档坐标下的外接框（含线宽/箭头头部余量）
    private bool silhouette_bounds(Widget owner, out double bx, out double by, out double bw, out double bh) {
        double pad = line_width * 0.5 + 1;
        bx = 0;
        by = 0;
        bw = 0;
        bh = 0;

        if (type == "rect" || type == "ellipse") {
            bx = x - pad;
            by = y - pad;
            bw = w + pad * 2;
            bh = h + pad * 2;
        } else if (type == "line" || type == "arrow") {
            double hl = Math.fmax(12.0, Math.fmin(48.0, line_width * 4.0)) + pad;
            bx = Math.fmin(x1, x2) - hl;
            by = Math.fmin(y1, y2) - hl;
            bw = Math.fabs(x2 - x1) + hl * 2;
            bh = Math.fabs(y2 - y1) + hl * 2;
        } else if (is_text_like()) {
            var layout = owner.create_pango_layout(repair_text(text));
            layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
            Pango.Rectangle ink;
            Pango.Rectangle logical;
            layout.get_pixel_extents(out ink, out logical);
            double left = Math.fmin(ink.x, logical.x);
            double top = Math.fmin(ink.y, logical.y);
            double right = Math.fmax(ink.x + ink.width, logical.x + logical.width);
            double bottom = Math.fmax(ink.y + ink.height, logical.y + logical.height);
            bx = x + left - pad;
            by = y + top - pad;
            bw = (right - left) + pad * 2;
            bh = (bottom - top) + pad * 2;
        } else {
            return false;
        }

        return bw > 0 && bh > 0;
    }

    // 分离式盒式模糊，两遍水平+垂直近似高斯；原地改 A8 掩膜的像素
    private void blur_a8(Cairo.ImageSurface surf, int radius) {
        if (radius < 1) return;
        int w = surf.get_width();
        int h = surf.get_height();
        int stride = surf.get_stride();
        if (w < 2 || h < 2) return;

        surf.flush();
        unowned uint8[] data = surf.get_data();

        for (int pass = 0; pass < 2; pass++) {
            box_blur_h(data, w, h, stride, radius);
            box_blur_v(data, w, h, stride, radius);
        }
        surf.mark_dirty();
    }

    private void box_blur_h(uint8[] d, int w, int h, int stride, int r) {
        int win = 2 * r + 1;
        uint8[] line = new uint8[w];
        for (int y = 0; y < h; y++) {
            int row = y * stride;
            for (int x = 0; x < w; x++) line[x] = d[row + x];

            int acc = 0;
            for (int i = -r; i <= r; i++) {
                int idx = i < 0 ? 0 : (i >= w ? w - 1 : i);
                acc += line[idx];
            }
            for (int x = 0; x < w; x++) {
                d[row + x] = (uint8)(acc / win);
                int add_idx = x + r + 1;
                int sub_idx = x - r;
                acc += line[add_idx >= w ? w - 1 : add_idx] - line[sub_idx < 0 ? 0 : sub_idx];
            }
        }
    }

    private void box_blur_v(uint8[] d, int w, int h, int stride, int r) {
        int win = 2 * r + 1;
        uint8[] col = new uint8[h];
        for (int x = 0; x < w; x++) {
            for (int y = 0; y < h; y++) col[y] = d[y * stride + x];

            int acc = 0;
            for (int i = -r; i <= r; i++) {
                int idx = i < 0 ? 0 : (i >= h ? h - 1 : i);
                acc += col[idx];
            }
            for (int y = 0; y < h; y++) {
                d[y * stride + x] = (uint8)(acc / win);
                int add_idx = y + r + 1;
                int sub_idx = y - r;
                acc += col[add_idx >= h ? h - 1 : add_idx] - col[sub_idx < 0 ? 0 : sub_idx];
            }
        }
    }

    private void draw_silhouette(Cairo.Context cr, Widget owner) {
        if (type == "rect") {
            // 面型的阴影画在“边框”上（沿描边路径 stroke），不跟着填充区域走
            cr.set_line_width(line_width);
            append_rect_path(cr);
            cr.stroke();
        } else if (type == "ellipse") {
            double rx = w / 2;
            double ry = h / 2;
            cr.set_line_width(line_width);
            cr.save();
            cr.translate(x + rx, y + ry);
            cr.scale(rx, ry);
            cr.arc(0, 0, 1, 0, 6.283185307179586);
            cr.restore();
            cr.stroke();
        } else if (type == "line") {
            cr.set_line_width(line_width);
            cr.set_line_cap(LineCap.ROUND);
            cr.move_to(x1, y1);
            cr.line_to(x2, y2);
            cr.stroke();
        } else if (type == "arrow") {
            // 必须显式带上线宽：draw_arrow 的箭杆粗细和箭头长度都由 line_width 推导，
            // 漏设就会退回 cairo 默认 2.0，画出细杆 + 短箭头 + 杆越过箭头的“第二支箭”。
            cr.set_line_width(line_width);
            draw_arrow(cr, x1, y1, x2, y2);
        } else if (is_text_like()) {
            var layout = owner.create_pango_layout(repair_text(text));
            layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
            cr.move_to(x, y);
            Pango.cairo_show_layout(cr, layout);
        }
    }

    public void draw(Cairo.Context cr, Widget owner, Pixbuf? background = null) {
        cr.save();
        cr.set_line_width(line_width);
        cr.set_source_rgba(stroke.red, stroke.green, stroke.blue, stroke.alpha);

        if (type == "rect") {
            cr.set_source_rgba(fill.red, fill.green, fill.blue, fill.alpha);
            append_rect_path(cr);
            cr.fill_preserve();
            cr.set_source_rgba(stroke.red, stroke.green, stroke.blue, stroke.alpha);
            cr.stroke();
        } else if (type == "ellipse") {
            double rx = w / 2;
            double ry = h / 2;
            cr.set_source_rgba(fill.red, fill.green, fill.blue, fill.alpha);
            cr.save();
            cr.translate(x + rx, y + ry);
            cr.scale(rx, ry);
            cr.arc(0, 0, 1, 0, 6.283185307179586);
            cr.restore();
            cr.fill_preserve();
            cr.set_source_rgba(stroke.red, stroke.green, stroke.blue, stroke.alpha);
            cr.stroke();
        } else if (type == "line") {
            cr.move_to(x1, y1);
            cr.line_to(x2, y2);
            cr.stroke();
        } else if (type == "arrow") {
            draw_arrow(cr, x1, y1, x2, y2);
        } else if (type == "mosaic") {
            // 马赛克由 MarkCanvas.render_document 负责先合成下方内容再低分辨率栅格化。
        } else if (type == "svg") {
            if (ensure_svg_handle() && w > 0 && h > 0) {
                cr.translate(x + w / 2.0, y + h / 2.0);
                cr.rotate(rotation * Math.PI / 180.0);
                cr.translate(-w / 2.0, -h / 2.0);
                // 双保险：即使 SVG 根节点设置了 overflow="visible"，视口框外的内容也不渲染。
                cr.rectangle(0, 0, w, h);
                cr.clip();
                c_svg_render(cr, svg_handle, svg_natural_w, svg_natural_h, w, h);
            }
        } else if (is_text_like()) {
            var layout = owner.create_pango_layout(repair_text(text));
            layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
            cr.move_to(x, y);
            Pango.cairo_show_layout(cr, layout);
        }

        cr.restore();
    }

    // 将低分辨率栅格面按 NEAREST 放大回马赛克选框，形成边界清晰的硬边颗粒。
    public void draw_pixelated_surface(Cairo.Context cr, ImageSurface small_surface) {
        int cols = small_surface.get_width();
        int rows = small_surface.get_height();
        if (cols <= 0 || rows <= 0 || w <= 0 || h <= 0) return;

        cr.save();
        cr.rectangle(x, y, w, h);
        cr.clip();
        cr.translate(x, y);
        cr.scale(w / (double)cols, h / (double)rows);
        cr.set_source_surface(small_surface, 0, 0);
        cr.get_source().set_filter(Cairo.Filter.NEAREST);
        cr.paint();
        cr.restore();
    }

    // 圆角路径：半径限制在 [0, min(w,h)/2]，0 时退化为普通矩形；阴影与本体共用同一路径
    private void append_rect_path(Cairo.Context cr) {
        double r = corner_radius;
        if (r < 0) r = 0;
        if (r > w / 2.0) r = w / 2.0;
        if (r > h / 2.0) r = h / 2.0;
        if (r < 0.01) {
            cr.rectangle(x, y, w, h);
            return;
        }

        double left = x;
        double top = y;
        double right = x + w;
        double bottom = y + h;
        cr.move_to(left + r, top);
        cr.line_to(right - r, top);
        cr.arc(right - r, top + r, r, -Math.PI / 2.0, 0);
        cr.arc(right - r, bottom - r, r, 0, Math.PI / 2.0);
        cr.arc(left + r, bottom - r, r, Math.PI / 2.0, Math.PI);
        cr.arc(left + r, top + r, r, Math.PI, 1.5 * Math.PI);
        cr.close_path();
    }

    // 箭杆用平头收在箭头内部，箭头画成实心三角形，保证箭尖是锐的（圆头粗线会盖掉尖）
    private void draw_arrow(Cairo.Context cr, double ax, double ay, double bx, double by) {
        double angle = Math.atan2(by - ay, bx - ax);
        double head_len = Math.fmax(12.0, Math.fmin(48.0, line_width * 4.0));
        double head_half = head_len * 0.45;
        double dir_x = Math.cos(angle);
        double dir_y = Math.sin(angle);
        double norm_x = -dir_y;
        double norm_y = dir_x;

        double shaft_end_x = bx - dir_x * head_len * 0.6;
        double shaft_end_y = by - dir_y * head_len * 0.6;

        var old_cap = cr.get_line_cap();
        cr.set_line_cap(LineCap.BUTT);
        cr.move_to(ax, ay);
        cr.line_to(shaft_end_x, shaft_end_y);
        cr.stroke();
        cr.set_line_cap(old_cap);

        double base_x = bx - dir_x * head_len;
        double base_y = by - dir_y * head_len;
        cr.move_to(bx, by);
        cr.line_to(base_x + norm_x * head_half, base_y + norm_y * head_half);
        cr.line_to(base_x - norm_x * head_half, base_y - norm_y * head_half);
        cr.close_path();
        cr.fill();
    }
}

private class HistoryState : Object {
    public MarkItem[] items;

    public HistoryState(MarkItem[] source) {
        items = {};
        // SVG 不纳入撤销/重做：快照只保存普通标注，撤销时也不会冲掉当前 SVG。
        foreach (var item in source) {
            if (item.type != "svg") items += item.clone();
        }
    }
}

public class MarkCanvas : DrawingArea {
    public signal void selection_changed();
    public signal void tool_changed(Tool tool);
    public signal void status_changed(string text);
    public signal void edit_text_requested();
    public signal void item_created(MarkItem item);
    public signal void zoom_changed(double value);
    public signal void modified(); // 画布内容被用户修改（非选择/缩放/加载）时发出
    public signal void history_changed();
    public signal void background_changed();

    public MarkItem[] items = {};
    public Pixbuf? background = null;
    public string background_path = "";
    public Tool tool = Tool.SELECT;
    public double zoom = 1.0;
    public double pan_x = 0;
    public double pan_y = 0;

    private const double MIN_ZOOM = 0.1;
    private const double MAX_ZOOM = 8.0;

    private MarkItem? draft = null;
    private double press_x = 0;
    private double press_y = 0;
    private double last_x = 0;
    private double last_y = 0;
    private double pointer_x = 0;
    private double pointer_y = 0;
    private bool pointer_valid = false;
    private bool dragging = false;
    private bool view_initialized = false;
    private bool panning = false;
    private double pan_press_x = 0;
    private double pan_press_y = 0;
    private double pan_origin_h = 0;
    private double pan_origin_v = 0;

    // 撤销/重做栈只记录文档对象快照，不记录缩放、平移等纯视图操作。
    private const int MAX_HISTORY = 100;
    private GenericArray<HistoryState> undo_stack = new GenericArray<HistoryState>();
    private GenericArray<HistoryState> redo_stack = new GenericArray<HistoryState>();
    private bool interaction_snapshot_active = false;
    private bool interaction_dirty = false;

    // 非文字图形的缩放手柄状态（控件坐标命中，文档坐标计算尺寸）
    private const double HANDLE_HALF = 4.5;
    private const double HANDLE_HIT = 9.0;
    private const double MIN_SHAPE_SIZE = 5.0;
    private bool resizing = false;
    private int resize_handle = -1;
    private bool rotating = false;
    private double rotate_orig_angle = 0;
    private double rotate_start_angle = 0;
    private double resize_orig_x = 0;
    private double resize_orig_y = 0;
    private double resize_orig_w = 0;
    private double resize_orig_h = 0;
    private double resize_orig_x1 = 0;
    private double resize_orig_y1 = 0;
    private double resize_orig_x2 = 0;
    private double resize_orig_y2 = 0;
    private double resize_press_x = 0;
    private double resize_press_y = 0;

    public MarkCanvas() {
        set_focusable(true);
        hexpand = true;
        vexpand = true;
        set_draw_func(on_draw);

        var click = new GestureClick();
        click.button = 1;
        click.pressed.connect(on_pressed);
        click.released.connect(on_released);
        add_controller(click);

        var motion = new EventControllerMotion();
        motion.enter.connect((x, y) => {
            pointer_x = x;
            pointer_y = y;
            pointer_valid = true;
        });
        motion.motion.connect(on_motion);
        motion.leave.connect(() => {
            pointer_valid = false;
            if (!resizing) set_cursor_from_name(null);
        });
        add_controller(motion);

        var wheel = new EventControllerScroll(EventControllerScrollFlags.VERTICAL);
        wheel.scroll.connect(on_scroll);
        add_controller(wheel);

        var pan = new GestureDrag();
        pan.button = 2;
        pan.drag_begin.connect(on_pan_begin);
        pan.drag_update.connect(on_pan_update);
        add_controller(pan);
    }

    public int doc_width() {
        return background != null ? background.width : 900;
    }

    public int doc_height() {
        return background != null ? background.height : 600;
    }

    private static double clamp_zoom(double value) {
        return Math.fmax(MIN_ZOOM, Math.fmin(MAX_ZOOM, value));
    }

    // 文档坐标 -> 控件坐标 / 控件坐标 -> 文档坐标（画布尺寸固定为窗口可视区，只靠 pan 平移）
    private double to_doc_x(double sx) {
        return (sx - pan_x) / zoom;
    }

    private double to_doc_y(double sy) {
        return (sy - pan_y) / zoom;
    }

    private void reset_view() {
        zoom = 1.0;
        double vw = get_width();
        double vh = get_height();
        if (vw > 2 && vh > 2) {
            pan_x = (vw - doc_width() * zoom) * 0.5;
            pan_y = (vh - doc_height() * zoom) * 0.5;
            view_initialized = true;
        } else {
            view_initialized = false;
        }
        zoom_changed.emit(zoom);
        queue_draw();
    }

    public void zoom_by(double factor) {
        if (pointer_valid) {
            apply_zoom(zoom * factor, pointer_x, pointer_y);
        } else {
            apply_zoom(zoom * factor);
        }
    }

    public void zoom_reset() {
        zoom = 1.0;
        center_document();
        zoom_changed.emit(zoom);
        queue_draw();
    }

    // 适应窗口：整页落在可视区内（上下左右各留 12px），小图也会放大。
    public void zoom_fit() {
        double vw = get_width();
        double vh = get_height();
        if (vw < 2 || vh < 2) return;

        zoom = clamp_zoom(Math.fmin((vw - 24) / doc_width(), (vh - 24) / doc_height()));
        center_document();
        zoom_changed.emit(zoom);
        queue_draw();
    }

    private void center_document() {
        double vw = get_width();
        double vh = get_height();
        if (vw < 2 || vh < 2) return;
        pan_x = (vw - doc_width() * zoom) * 0.5;
        pan_y = (vh - doc_height() * zoom) * 0.5;
    }

    // 以控件坐标 (anchor_x, anchor_y) 为锚点缩放，锚点下的文档像素保持不动。
    private void apply_zoom(double target, double anchor_x = -1, double anchor_y = -1) {
        target = clamp_zoom(target);
        if (Math.fabs(target - zoom) < 0.0001) return;

        if (anchor_x < 0 || anchor_y < 0) {
            anchor_x = get_width() * 0.5;
            anchor_y = get_height() * 0.5;
        }

        double doc_x = to_doc_x(anchor_x);
        double doc_y = to_doc_y(anchor_y);

        zoom = target;
        pan_x = anchor_x - doc_x * zoom;
        pan_y = anchor_y - doc_y * zoom;

        zoom_changed.emit(zoom);
        queue_draw();
    }

    private bool on_scroll(EventControllerScroll scroll, double dx, double dy) {
        if (dy == 0) return false;
        double anchor_x = pointer_valid ? pointer_x : -1;
        double anchor_y = pointer_valid ? pointer_y : -1;
        apply_zoom(zoom * Math.pow(1.15, -dy), anchor_x, anchor_y);
        return true;
    }

    // 中键拖动平移：画布不移动，直接移动视图偏移，指针位移就是画面位移。
    private void on_pan_begin(GestureDrag gesture, double x, double y) {
        pan_origin_h = pan_x;
        pan_origin_v = pan_y;
    }

    private void on_pan_update(GestureDrag gesture, double offset_x, double offset_y) {
        pan_x = pan_origin_h + offset_x;
        pan_y = pan_origin_v + offset_y;
        queue_draw();
    }

    public MarkItem? selected_item() {
        foreach (var item in items) {
            if (item.selected) return item;
        }
        return null;
    }

    public void clear_selection() {
        foreach (var item in items) item.selected = false;
        selection_changed.emit();
        queue_draw();
    }

    public void delete_selected() {
        bool removed = false;
        bool removed_svg_only = true;
        foreach (var item in items) {
            if (item.selected) {
                removed = true;
                if (item.type != "svg") removed_svg_only = false;
            }
        }
        if (!removed) return;

        // SVG 直接删除、不进撤销栈；若同时删除了普通标注，仅普通标注进历史快照。
        if (!removed_svg_only) push_undo_snapshot();
        MarkItem[] next = {};
        foreach (var item in items) {
            if (!item.selected) next += item;
        }
        items = next;
        modified.emit();
        selection_changed.emit();
        queue_draw();
        status_changed.emit(tr("已删除选中对象"));
    }

    public void cancel_draft() {
        if (draft == null) return;
        draft = null;
        queue_draw();
    }

    public bool can_undo() {
        return undo_stack.length > 0;
    }

    public bool can_redo() {
        return redo_stack.length > 0;
    }

    public void push_undo_snapshot() {
        undo_stack.add(new HistoryState(items));
        while (undo_stack.length > MAX_HISTORY) undo_stack.remove_index(0);
        redo_stack.remove_range(0, redo_stack.length);
        history_changed.emit();
    }

    public void undo() {
        if (undo_stack.length == 0) return;
        redo_stack.add(new HistoryState(items));
        var state = undo_stack[undo_stack.length - 1];
        undo_stack.remove_index(undo_stack.length - 1);
        apply_history_state(state);
        status_changed.emit(tr("已撤销"));
    }

    public void redo() {
        if (redo_stack.length == 0) return;
        undo_stack.add(new HistoryState(items));
        var state = redo_stack[redo_stack.length - 1];
        redo_stack.remove_index(redo_stack.length - 1);
        apply_history_state(state);
        status_changed.emit(tr("已重做"));
    }

    private void clear_history() {
        undo_stack.remove_range(0, undo_stack.length);
        redo_stack.remove_range(0, redo_stack.length);
        interaction_snapshot_active = false;
        interaction_dirty = false;
        history_changed.emit();
    }

    private void apply_history_state(HistoryState state) {
        MarkItem[] restored = {};
        // 当前画布上的 SVG 原样保留，不受普通标注撤销/重做的影响。
        foreach (var item in items) {
            if (item.type == "svg") restored += item;
        }
        foreach (var item in state.items) restored += item.clone();
        items = restored;
        draft = null;
        dragging = false;
        resizing = false;
        rotating = false;
        panning = false;
        resize_handle = -1;
        interaction_snapshot_active = false;
        interaction_dirty = false;
        set_cursor_from_name(null);
        history_changed.emit();
        selection_changed.emit();
        modified.emit();
        queue_draw();
    }

    private void begin_interaction_snapshot() {
        push_undo_snapshot();
        interaction_snapshot_active = true;
        interaction_dirty = false;
    }

    // 只点击选中而未移动/缩放时，撤掉刚压入的空快照，避免产生无效果历史。
    private void finish_interaction_snapshot() {
        if (!interaction_snapshot_active) return;
        if (!interaction_dirty && undo_stack.length > 0) {
            undo_stack.remove_index(undo_stack.length - 1);
            history_changed.emit();
        }
        interaction_snapshot_active = false;
        interaction_dirty = false;
    }

    // 自测用：按控件屏幕坐标走完整的 pressed/motion/released 与 on_draw 路径。
    public string run_mosaic_gesture_test() {
        var bg = new Pixbuf(Colorspace.RGB, false, 8, 200, 200);
        bg.fill(0xffffffffu);
        unowned uint8[] px = bg.get_pixels();
        int stride = bg.get_rowstride();
        int ch = bg.get_n_channels();
        for (int yy = 0; yy < 200; yy++) {
            for (int xx = 0; xx < 200; xx++) {
                if (((xx / 6) + (yy / 6)) % 2 == 0) {
                    int o = yy * stride + xx * ch;
                    px[o] = 20;
                    px[o + 1] = 80;
                    px[o + 2] = 180;
                    px[o + 3] = 255;
                }
            }
        }
        background = bg;
        background_path = "";
        items = {};
        tool = Tool.MOSAIC;
        zoom = 2.0;
        pan_x = 20;
        pan_y = 30;
        view_initialized = true;
        clear_history();
        item_created.connect((item) => { item.block_size = 7; });

        var click = new GestureClick();
        on_pressed(click, 1, 40, 50);   // 文档 (10, 10)
        var motion = new EventControllerMotion();
        on_motion(motion, 140, 170);    // 文档 (60, 70)
        string preview_error = check_mosaic_state("draft", true);
        if (preview_error != "") return preview_error;
        on_released(click, 1, 140, 170);

        string placed_error = check_mosaic_state("placed", false);
        if (placed_error != "") return placed_error;

        // 将画布实际 on_draw 输出到 Cairo surface，检查马赛克选框内部像素确实被改写。
        var with_surface = new ImageSurface(Format.ARGB32, 300, 300);
        var wc = new Cairo.Context(with_surface);
        on_draw(this, wc, 300, 300);
        with_surface.flush();

        var saved_items = items;
        items = {};
        var plain_surface = new ImageSurface(Format.ARGB32, 300, 300);
        var pc = new Cairo.Context(plain_surface);
        on_draw(this, pc, 300, 300);
        plain_surface.flush();
        items = saved_items;

        unowned uint8[] wd = with_surface.get_data();
        unowned uint8[] pd = plain_surface.get_data();
        int wstride = with_surface.get_stride();
        int changed = 0;
        int sampled = 0;
        // 框内屏幕范围约为 x=40..140, y=50..170（留 4px 避开选中虚框）
        for (int sy = 56; sy < 164; sy += 2) {
            for (int sx = 46; sx < 134; sx += 2) {
                sampled++;
                int o = sy * wstride + sx * 4;
                int diff = (int)Math.fabs((double)wd[o] - pd[o]) +
                           (int)Math.fabs((double)wd[o + 1] - pd[o + 1]) +
                           (int)Math.fabs((double)wd[o + 2] - pd[o + 2]);
                if (diff > 15) changed++;
            }
        }
        if (changed < sampled / 10) {
            return "on_draw interior unchanged: changed=%d/%d".printf(changed, sampled);
        }
        tool = Tool.SELECT;
        return "";
    }

    private string check_mosaic_state(string stage, bool is_draft) {
        var target = is_draft ? draft : (items.length > 0 ? items[0] : null);
        if (target == null) return stage + ": target is null";
        if (target.type != "mosaic") return stage + ": wrong type " + target.type;
        if (Math.fabs(target.x - 10) > 0.01 || Math.fabs(target.y - 10) > 0.01 ||
            Math.fabs(target.w - 50) > 0.01 || Math.fabs(target.h - 60) > 0.01) {
            return "%s: wrong bounds %.2f,%.2f %.2fx%.2f".printf(stage, target.x, target.y, target.w, target.h);
        }
        if (!is_draft && (tool != Tool.SELECT || !target.selected)) {
            return stage + ": finish_placement state wrong";
        }
        return "";
    }

    // 自测：走真实 pressed/motion/released 路径验证 SVG 旋转、缩放手柄、不纳入撤销与直接删除。
    public string run_svg_gesture_test(File svg_file) {
        background = new Pixbuf(Colorspace.RGB, false, 8, 400, 300);
        background.fill(0xffffffffu);
        items = {};
        tool = Tool.SELECT;
        zoom = 1.0;
        pan_x = 0;
        pan_y = 0;
        view_initialized = true;
        clear_history();

        try {
            import_svg(svg_file);
        } catch (Error e) {
            return "import failed: " + e.message;
        }
        if (items.length != 1 || items[0].type != "svg" || !items[0].selected || tool != Tool.SELECT) {
            return "import state wrong";
        }
        if (can_undo() || can_redo()) return "import must not enter undo stack";
        var item = items[0];
        double orig_w = item.w;
        double orig_h = item.h;

        // 1) 拖动顶部旋转手柄（初始在正上方），把指针移到正右方，应旋转约 +90°。
        var click = new GestureClick();
        var motion = new EventControllerMotion();
        var rp = svg_handle_screen(item, 8);
        double ccx = (item.x + item.w * 0.5) * zoom + pan_x;
        double ccy = (item.y + item.h * 0.5) * zoom + pan_y;
        double radius = ccx - rp[0] != 0 ? Math.hypot(ccx - rp[0], ccy - rp[1]) : 60;
        on_pressed(click, 1, rp[0], rp[1]);
        on_motion(motion, ccx + radius, ccy);
        on_released(click, 1, ccx + radius, ccy);
        if (Math.fabs(item.rotation - 90.0) > 3.0) {
            return "rotation handle failed: rotation=%.2f".printf(item.rotation);
        }
        if (can_undo()) return "rotation must not enter undo stack";

        // 2) 拖动角手柄沿对角向外缩放，尺寸必须变化且不产生历史。
        var hp4 = svg_handle_screen(item, 4);
        double sc_cx = (item.x + item.w * 0.5) * zoom + pan_x;
        double sc_cy = (item.y + item.h * 0.5) * zoom + pan_y;
        double tx4 = sc_cx + (hp4[0] - sc_cx) * 1.5;
        double ty4 = sc_cy + (hp4[1] - sc_cy) * 1.5;
        on_pressed(click, 1, hp4[0], hp4[1]);
        on_motion(motion, tx4, ty4);
        on_released(click, 1, tx4, ty4);
        if (Math.fabs(item.w - orig_w) < 1.0 && Math.fabs(item.h - orig_h) < 1.0) {
            return "resize handle did not scale SVG";
        }
        if (can_undo()) return "scale must not enter undo stack";

        // 2b) 上下左右边中点不再提供句柄；四角缩放始终锁定纵横比；旋转始终锁 15° 一格。
        item.rotation = 0;
        int[] edge_handles = { 1, 3, 5, 7 };
        foreach (int eh in edge_handles) {
            var ep = svg_handle_screen(item, eh);
            if (hit_resize_handle(ep[0], ep[1]) != -1) {
                return "edge midpoint handle must not be active";
            }
        }
        double aspect0 = item.w / item.h;
        var hp4b = svg_handle_screen(item, 4);
        on_pressed(click, 1, hp4b[0], hp4b[1]);
        on_motion(motion, hp4b[0] + 60, hp4b[1] - 15);
        on_released(click, 1, hp4b[0] + 60, hp4b[1] - 15);
        if (Math.fabs((item.w / item.h) - aspect0) > 0.01 || item.w <= orig_w * 0.5) {
            return "corner resize must always lock aspect ratio";
        }
        double snap_rot = compute_svg_rotation(0, 0, 38.0 * Math.PI / 180.0);
        if (Math.fabs(snap_rot - 45.0) > 0.01) {
            return "rotation must always snap to 15-degree steps";
        }
        // 遍历全部 24 个 15° 档位（含 librsvg 旧绘制路径易崩溃的 45°/135°）及非整数尺寸渲染，确认不崩溃。
        var stress_surface = new ImageSurface(Format.ARGB32, 600, 500);
        var stress_cr = new Cairo.Context(stress_surface);
        for (int deg = 0; deg < 360; deg += 15) {
            item.rotation = deg;
            item.w = 211.155649;
            item.h = 140.770433;
            stress_cr.save();
            stress_cr.identity_matrix();
            stress_cr.set_operator(Operator.CLEAR);
            stress_cr.paint();
            stress_cr.restore();
            stress_cr.save();
            item.draw(stress_cr, this);
            stress_cr.restore();
        }
        stress_surface.flush();
        item.rotation = 0;

        // 3) 普通标注的撤销与重做都不应移除 SVG。
        var extra = new MarkItem("rect");
        extra.x = 5; extra.y = 5; extra.w = 30; extra.h = 30;
        push_undo_snapshot();
        MarkItem[] with_extra = items;
        with_extra += extra;
        items = with_extra;
        undo();
        if (items.length != 1 || items[0].type != "svg") return "undo normal item must preserve only SVG";
        redo();
        int svg_count = 0;
        foreach (var it in items) if (it.type == "svg") svg_count++;
        if (svg_count != 1) return "redo must preserve exactly one SVG";
        undo();
        if (items.length != 1 || items[0].type != "svg") return "second undo should leave only SVG";

        // 4) 渲染 PNG 验证矢量内容真的画出来。
        string test_png = GLib.Path.build_filename("/tmp", "vm-svg-selftest-%u.png".printf(Random.next_int()));
        try {
            export_png(File.new_for_path(test_png));
            var pb = new Pixbuf.from_file(test_png);
            unowned uint8[] px = pb.get_pixels();
            int stride = pb.get_rowstride();
            int ch = pb.get_n_channels();
            int colored = 0;
            for (int yy = 0; yy < pb.height; yy += 2) {
                for (int xx = 0; xx < pb.width; xx += 2) {
                    int o = yy * stride + xx * ch;
                    if (px[o] < 230 || px[o + 1] < 230 || px[o + 2] < 230) colored++;
                }
            }
            FileUtils.remove(test_png);
            if (colored < 50) return "SVG render produced too few non-white pixels: %d".printf(colored);
        } catch (Error e) {
            FileUtils.remove(test_png);
            return "SVG export render failed: " + e.message;
        }

        // 5) 直接删除且不产生可撤销历史；undo 也不能把 SVG 找回来。
        clear_history();
        item.selected = true;
        delete_selected();
        if (items.length != 0 || can_undo()) return "direct SVG delete left items or history";
        undo();
        if (items.length != 0) return "SVG delete must not be undoable";

        tool = Tool.SELECT;
        return "";
    }

    // 序号字符：❶–❾，与数字 1–9 一一对应
    public static string sequence_text_for(int n) {
        switch (n) {
            case 1: return "❶";
            case 2: return "❷";
            case 3: return "❸";
            case 4: return "❹";
            case 5: return "❺";
            case 6: return "❻";
            case 7: return "❼";
            case 8: return "❽";
            case 9: return "❾";
            default: return "";
        }
    }

    // 取当前 1..9 中最小的未占用序号：删除中间的某个序号后，下一次自然从该缺号补齐
    public int next_sequence_number() {
        bool[] used = new bool[10];
        foreach (var item in items) {
            if (item.type != "number") continue;
            for (int n = 1; n <= 9; n++) {
                if (item.text == sequence_text_for(n)) used[n] = true;
            }
        }
        for (int n = 1; n <= 9; n++) {
            if (!used[n]) return n;
        }
        return 0;
    }

    public void load_background(File file) throws Error {
        var path = file.get_path();
        background = new Pixbuf.from_file(path);
        background_path = path;
        items = {};
        draft = null;
        clear_history();
        reset_view();
        background_changed.emit();
        selection_changed.emit();
        queue_draw();
        status_changed.emit(tr("已打开图片：%s").printf(path));
    }

    // 拖放图片替换背景：保留已放置的图形及其坐标，只更新底图与标题栏文件名。
    public void replace_background(File file) throws Error {
        var path = file.get_path();
        var pb = new Pixbuf.from_file(path);
        background = pb;
        background_path = path;
        reset_view();
        background_changed.emit();
        modified.emit();
        queue_draw();
        status_changed.emit(tr("已打开图片：%s").printf(path));
    }

    public void import_svg(File file) throws Error {
        uint8[] contents;
        file.load_contents(null, out contents, null);
        var item = new MarkItem("svg");
        item.set_svg_base64(GLib.Base64.encode(contents));
        item.shadow = false;

        // 默认尺寸不超过文档 40%，保持原始宽高比，落在当前可视区域中心。
        double vw = doc_width();
        double vh = doc_height();
        double scale = Math.fmin(1.0, Math.fmin(vw * 0.4 / item.svg_natural_w, vh * 0.4 / item.svg_natural_h));
        item.w = Math.fmax(20.0, item.svg_natural_w * scale);
        item.h = Math.fmax(20.0, item.svg_natural_h * scale);
        double cx = get_width() > 2 ? to_doc_x(get_width() * 0.5) : vw * 0.5;
        double cy = get_height() > 2 ? to_doc_y(get_height() * 0.5) : vh * 0.5;
        item.x = cx - item.w * 0.5;
        item.y = cy - item.h * 0.5;

        // 不调用 push_undo_snapshot：导入 SVG 不进撤销栈。
        MarkItem[] next_items = items;
        next_items += item;
        items = next_items;
        finish_placement(item);
    }

    public void export_png(File file) throws Error {
        var surface = new ImageSurface(Format.ARGB32, doc_width(), doc_height());
        var cr = new Cairo.Context(surface);
        render_document(cr);
        surface.write_to_png(file.get_path());
        status_changed.emit(tr("PNG 已导出：%s").printf(file.get_path()));
    }

    private static bool rgba_differs(RGBA a, RGBA b) {
        return Math.fabs(a.red - b.red) > 1e-6 ||
               Math.fabs(a.green - b.green) > 1e-6 ||
               Math.fabs(a.blue - b.blue) > 1e-6 ||
               Math.fabs(a.alpha - b.alpha) > 1e-6;
    }

    private static void set_double_changed(KeyFile kf, string group, string key, double value, double def) {
        if (Math.fabs(value - def) > 1e-6) kf.set_double(group, key, value);
    }

    public void save_project(File file) throws Error {
        var kf = new KeyFile();
        kf.set_string("project", "version", "2");
        kf.set_string("background", "path", background_path);
        kf.set_integer("background", "width", doc_width());
        kf.set_integer("background", "height", doc_height());

        var defaults = new MarkItem("rect", false);
        RGBA stroke_default = {};
        stroke_default.parse("#e53935");
        RGBA fill_default = {};
        fill_default.parse("#1e88e533");

        for (int i = 0; i < items.length; i++) {
            var item = items[i];
            // 分组名直接复用 id，避免 [item-0] 与 id=item-1 两套编号不一致。
            var section = item.id;
            kf.set_string(section, "type", item.type);

            // 只写当前类型用到的几何属性，且值为 0 时保持默认即可。
            if (!item.is_line_like()) {
                set_double_changed(kf, section, "x", item.x, 0);
                set_double_changed(kf, section, "y", item.y, 0);
                set_double_changed(kf, section, "w", item.w, 0);
                set_double_changed(kf, section, "h", item.h, 0);
            } else {
                set_double_changed(kf, section, "x1", item.x1, 0);
                set_double_changed(kf, section, "y1", item.y1, 0);
                set_double_changed(kf, section, "x2", item.x2, 0);
                set_double_changed(kf, section, "y2", item.y2, 0);
            }

            bool has_stroke = item.type != "mosaic" && item.type != "svg";
            bool has_fill = item.type == "rect" || item.type == "ellipse";
            bool has_width = item.type == "rect" || item.type == "ellipse" || item.is_line_like();
            bool has_shadow = has_stroke;

            if (has_stroke && rgba_differs(item.stroke, stroke_default)) {
                kf.set_string(section, "stroke", item.stroke.to_string());
            }
            if (has_fill && rgba_differs(item.fill, fill_default)) {
                kf.set_string(section, "fill", item.fill.to_string());
            }
            if (has_width) set_double_changed(kf, section, "line_width", item.line_width, 5);
            if (item.type == "rect") set_double_changed(kf, section, "corner_radius", item.corner_radius, 20);
            if (item.type == "mosaic") set_double_changed(kf, section, "block_size", item.block_size, 12);

            if (has_shadow) {
                if (item.shadow != true) kf.set_boolean(section, "shadow", item.shadow);
                set_double_changed(kf, section, "shadow_dx", item.shadow_dx, 2);
                set_double_changed(kf, section, "shadow_dy", item.shadow_dy, 2);
                set_double_changed(kf, section, "shadow_blur", item.shadow_blur, 2);
            }

            if (item.is_text_like()) {
                if (item.font_desc != defaults.font_desc) kf.set_string(section, "font", item.font_desc);
                // 序号文本天然不同于构造默认值 "Text"，因此也会被保留。
                if (item.text != "Text") kf.set_string(section, "text", item.text);
            }

            if (item.type == "svg") {
                kf.set_string(section, "svg_data", item.svg_data);
                set_double_changed(kf, section, "svg_natural_w", item.svg_natural_w, 100);
                set_double_changed(kf, section, "svg_natural_h", item.svg_natural_h, 100);
                set_double_changed(kf, section, "rotation", item.rotation, 0);
            }
        }

        kf.save_to_file(file.get_path());
        status_changed.emit(tr("工程已保存：%s").printf(file.get_path()));
    }

    public void load_project(File file) throws Error {
        var kf = new KeyFile();
        kf.load_from_file(file.get_path(), KeyFileFlags.NONE);

        string path = kf.has_key("background", "path") ? kf.get_string("background", "path") : "";
        if (path != null && path.length > 0 && File.new_for_path(path).query_exists()) {
            background = new Pixbuf.from_file(path);
            background_path = path;
        } else {
            background = null;
            background_path = "";
        }

        reset_view();

        MarkItem[] loaded = {};
        // 按分组遍历，兼容以 id 命名的分组以及旧版不连续的 [item-N] 分组。
        foreach (string group in kf.get_groups()) {
            if (group == "project" || group == "background" || !kf.has_key(group, "type")) continue;

            var type = kf.get_string(group, "type");
            var item = new MarkItem(type);
            string saved_id = kf.has_key(group, "id") ? kf.get_string(group, "id") : group;
            if (saved_id != null && saved_id != "") item.id = saved_id;
            if (item.id.has_prefix("item-")) {
                int n = int.parse(item.id.substring(5));
                if (n >= MarkItem.next_id) MarkItem.next_id = n + 1;
            }

            if (kf.has_key(group, "x")) item.x = kf.get_double(group, "x");
            if (kf.has_key(group, "y")) item.y = kf.get_double(group, "y");
            if (kf.has_key(group, "w")) item.w = kf.get_double(group, "w");
            if (kf.has_key(group, "h")) item.h = kf.get_double(group, "h");
            if (kf.has_key(group, "x1")) item.x1 = kf.get_double(group, "x1");
            if (kf.has_key(group, "y1")) item.y1 = kf.get_double(group, "y1");
            if (kf.has_key(group, "x2")) item.x2 = kf.get_double(group, "x2");
            if (kf.has_key(group, "y2")) item.y2 = kf.get_double(group, "y2");
            if (kf.has_key(group, "stroke")) item.stroke.parse(kf.get_string(group, "stroke"));
            if (kf.has_key(group, "fill")) item.fill.parse(kf.get_string(group, "fill"));
            if (kf.has_key(group, "line_width")) item.line_width = kf.get_double(group, "line_width");
            if (kf.has_key(group, "corner_radius")) item.corner_radius = kf.get_double(group, "corner_radius");
            if (kf.has_key(group, "block_size")) item.block_size = kf.get_double(group, "block_size");
            if (kf.has_key(group, "shadow")) item.shadow = kf.get_boolean(group, "shadow");
            if (kf.has_key(group, "shadow_dx")) item.shadow_dx = kf.get_double(group, "shadow_dx");
            if (kf.has_key(group, "shadow_dy")) item.shadow_dy = kf.get_double(group, "shadow_dy");
            if (kf.has_key(group, "shadow_blur")) item.shadow_blur = kf.get_double(group, "shadow_blur");
            if (kf.has_key(group, "font")) item.font_desc = normalize_font(kf.get_string(group, "font"));
            if (kf.has_key(group, "text")) item.text = repair_text(kf.get_string(group, "text"));
            if (kf.has_key(group, "rotation")) item.rotation = kf.get_double(group, "rotation");
            if (item.type == "svg" && kf.has_key(group, "svg_data")) {
                item.svg_data = kf.get_string(group, "svg_data");
                if (kf.has_key(group, "svg_natural_w")) item.svg_natural_w = kf.get_double(group, "svg_natural_w");
                if (kf.has_key(group, "svg_natural_h")) item.svg_natural_h = kf.get_double(group, "svg_natural_h");
            }
            loaded += item;
        }

        items = loaded;
        draft = null;
        clear_history();
        background_changed.emit();
        queue_draw();
        selection_changed.emit();
        status_changed.emit(tr("工程已打开：%s").printf(file.get_path()));
    }

    private void on_draw(DrawingArea area, Cairo.Context cr, int w, int h) {
        if (!view_initialized && w > 2 && h > 2) {
            view_initialized = true;
            pan_x = (w - doc_width() * zoom) * 0.5;
            pan_y = (h - doc_height() * zoom) * 0.5;
        }

        // 工作区底色
        cr.set_source_rgb(0.13, 0.13, 0.15);
        cr.paint();

        cr.save();
        cr.translate(pan_x, pan_y);
        cr.scale(zoom, zoom);
        render_document(cr);
        cr.restore();

        // 页面边框
        cr.save();
        cr.set_source_rgba(0, 0, 0, 0.55);
        cr.set_line_width(1);
        cr.rectangle(pan_x, pan_y, doc_width() * zoom, doc_height() * zoom);
        cr.stroke();
        cr.restore();

        draw_selection_overlay(cr);
    }

    private void render_document(Cairo.Context cr) {
        cr.set_source_rgb(1, 1, 1);
        cr.rectangle(0, 0, doc_width(), doc_height());
        cr.fill();

        if (background != null) {
            Gdk.cairo_set_source_pixbuf(cr, background, 0, 0);
            cr.paint();
        }

        int item_index = 0;
        foreach (var item in items) {
            if (item.type == "mosaic") {
                draw_mosaic_item(cr, item, item_index);
            } else {
                item.draw_shadow(cr, this);
                item.draw(cr, this, background);
            }
            item_index++;
        }
        if (draft != null) {
            if (draft.type == "mosaic") {
                draw_mosaic_item(cr, draft, items.length);
            } else {
                draft.draw_shadow(cr, this);
                draft.draw(cr, this, background);
            }
        }
    }

    // 把马赛克选框下方的完整画面（底图 + 已放置的其它标注）直接栅格化到 cols×rows 小图，
    // 再最近邻放大。相比先 Pixbuf 均值缩小，矢量图形/文字同样能被打马赛克，且变换完全走当前 Cairo CTM。
    private void draw_mosaic_item(Cairo.Context target_cr, MarkItem item, int prior_count) {
        if (item.w <= 0 || item.h <= 0) return;
        double bs = Math.fmax(2.0, Math.fmin(50.0, Math.round(item.block_size)));
        int cols = (int)Math.fmax(1, Math.ceil(item.w / bs));
        int rows = (int)Math.fmax(1, Math.ceil(item.h / bs));

        var small_surface = new ImageSurface(Format.ARGB32, cols, rows);
        var sc = new Cairo.Context(small_surface);
        sc.scale(cols / item.w, rows / item.h);
        sc.translate(-item.x, -item.y);

        sc.set_source_rgb(1, 1, 1);
        sc.rectangle(item.x, item.y, item.w, item.h);
        sc.fill();

        if (background != null) {
            Gdk.cairo_set_source_pixbuf(sc, background, 0, 0);
            sc.paint();
        }

        int count = prior_count < items.length ? prior_count : items.length;
        for (int i = 0; i < count; i++) {
            var other = items[i];
            if (other.type == "mosaic") {
                draw_mosaic_item(sc, other, i);
            } else {
                other.draw_shadow(sc, this);
                other.draw(sc, this, background);
            }
        }
        small_surface.flush();
        item.draw_pixelated_surface(target_cr, small_surface);
    }

    private void draw_selection_overlay(Cairo.Context cr) {
        cr.save();
        double[] dash = { 4, 4 };
        cr.set_dash(dash, 0);
        cr.set_line_width(1.3);
        cr.set_source_rgba(0.1, 0.1, 0.1, 0.8);

        foreach (var item in items) {
            if (!item.selected) continue;

            if (item.type == "svg") {
                // SVG 外框与手柄随 rotation 一起旋转；顶部外伸圆点用于拖拽旋转。
                double[] ox = new double[4];
                double[] oy = new double[4];
                int[] corner_handles = { 0, 2, 4, 6 };
                for (int i = 0; i < 4; i++) {
                    var p = svg_handle_screen(item, corner_handles[i]);
                    ox[i] = p[0];
                    oy[i] = p[1];
                }
                cr.move_to(ox[0], oy[0]);
                for (int i = 1; i < 4; i++) cr.line_to(ox[i], oy[i]);
                cr.close_path();
                cr.stroke();

                cr.set_dash(null, 0);
                var top_mid = svg_handle_screen(item, 1);
                var rot_p = svg_handle_screen(item, 8);
                cr.move_to(top_mid[0], top_mid[1]);
                cr.line_to(rot_p[0], rot_p[1]);
                cr.stroke();
                draw_circle_handle(cr, rot_p[0], rot_p[1]);
                foreach (int ch in corner_handles) {
                    var hp = svg_handle_screen(item, ch);
                    draw_square_handle(cr, hp[0], hp[1]);
                }
                cr.set_dash(dash, 0);
                continue;
            }

            var b = item.bounds();
            double sx = b[0] * zoom + pan_x - 4;
            double sy = b[1] * zoom + pan_y - 4;
            double sw = b[2] * zoom + 8;
            double sh = b[3] * zoom + 8;
            cr.rectangle(sx, sy, sw, sh);
            cr.stroke();

            // 文字和序号只保留虚框，不提供缩放手柄
            if (item.is_text_like()) continue;
            cr.set_dash(null, 0);
            if (item.is_line_like()) {
                // 直线/箭头用两端圆点调整端点位置，避免水平/垂直线手柄重叠
                double ex1 = item.x1 * zoom + pan_x;
                double ey1 = item.y1 * zoom + pan_y;
                double ex2 = item.x2 * zoom + pan_x;
                double ey2 = item.y2 * zoom + pan_y;
                draw_circle_handle(cr, ex1, ey1);
                draw_circle_handle(cr, ex2, ey2);
            } else {
                double[] hx = { sx, sx + sw / 2.0, sx + sw, sx + sw, sx + sw, sx + sw / 2.0, sx, sx };
                double[] hy = { sy, sy, sy, sy + sh / 2.0, sy + sh, sy + sh, sy + sh, sy + sh / 2.0 };
                for (int i = 0; i < 8; i++) {
                    draw_square_handle(cr, hx[i], hy[i]);
                }
            }
            // 恢复虚线样式，供后续选中项继续绘制
            cr.set_dash(dash, 0);
        }
        cr.restore();
    }

    private void draw_square_handle(Cairo.Context cr, double cx, double cy) {
        cr.set_source_rgba(1, 1, 1, 0.96);
        cr.rectangle(cx - HANDLE_HALF, cy - HANDLE_HALF, HANDLE_HALF * 2, HANDLE_HALF * 2);
        cr.fill_preserve();
        cr.set_source_rgba(0.12, 0.12, 0.14, 0.95);
        cr.set_line_width(1.2);
        cr.stroke();
    }

    private void draw_circle_handle(Cairo.Context cr, double cx, double cy) {
        cr.set_source_rgba(1, 1, 1, 0.96);
        cr.arc(cx, cy, HANDLE_HALF + 0.5, 0, 6.283185307179586);
        cr.fill_preserve();
        cr.set_source_rgba(0.12, 0.12, 0.14, 0.95);
        cr.set_line_width(1.2);
        cr.stroke();
    }

    // SVG 手柄屏幕坐标：0..7 为四角与四边中点，8 为上方旋转手柄。
    private double[] svg_handle_screen(MarkItem item, int handle) {
        double hw = item.w / 2.0;
        double hh = item.h / 2.0;
        double lx = 0;
        double ly = 0;
        switch (handle) {
            case 0: lx = -hw; ly = -hh; break;
            case 1: lx = 0;   ly = -hh; break;
            case 2: lx = hw;  ly = -hh; break;
            case 3: lx = hw;  ly = 0;   break;
            case 4: lx = hw;  ly = hh;  break;
            case 5: lx = 0;   ly = hh;  break;
            case 6: lx = -hw; ly = hh;  break;
            case 7: lx = -hw; ly = 0;   break;
            case 8: lx = 0;   ly = -hh - 28.0 / zoom; break;
        }
        double a = item.rotation * Math.PI / 180.0;
        double rx = lx * Math.cos(a) - ly * Math.sin(a);
        double ry = lx * Math.sin(a) + ly * Math.cos(a);
        double cx = item.x + hw;
        double cy = item.y + hh;
        return new double[] { (cx + rx) * zoom + pan_x, (cy + ry) * zoom + pan_y };
    }

    // 返回值：矩形/椭圆 0..7（NW,N,NE,E,SE,S,SW,W）；直线/箭头 0=起点、1=终点；SVG 仅四角 0/2/4/6 和旋转 8。
    private int hit_resize_handle(double sx, double sy) {
        var item = selected_item();
        if (item == null || item.is_text_like()) return -1;

        if (item.type == "svg") {
            int[] handles = { 8, 0, 2, 4, 6 };
            foreach (int i in handles) {
                var hp = svg_handle_screen(item, i);
                if (Math.fabs(sx - hp[0]) <= HANDLE_HIT && Math.fabs(sy - hp[1]) <= HANDLE_HIT) return i;
            }
            return -1;
        }

        if (item.is_line_like()) {
            double[] px = { item.x1 * zoom + pan_x, item.x2 * zoom + pan_x };
            double[] py = { item.y1 * zoom + pan_y, item.y2 * zoom + pan_y };
            for (int i = 0; i < 2; i++) {
                if (Math.fabs(sx - px[i]) <= HANDLE_HIT && Math.fabs(sy - py[i]) <= HANDLE_HIT) return i;
            }
            return -1;
        }

        var b = item.bounds();
        double rx = b[0] * zoom + pan_x - 4;
        double ry = b[1] * zoom + pan_y - 4;
        double rw = b[2] * zoom + 8;
        double rh = b[3] * zoom + 8;
        double[] hx = { rx, rx + rw / 2.0, rx + rw, rx + rw, rx + rw, rx + rw / 2.0, rx, rx };
        double[] hy = { ry, ry, ry, ry + rh / 2.0, ry + rh, ry + rh, ry + rh, ry + rh / 2.0 };
        for (int i = 0; i < 8; i++) {
            if (Math.fabs(sx - hx[i]) <= HANDLE_HIT && Math.fabs(sy - hy[i]) <= HANDLE_HIT) return i;
        }
        return -1;
    }

    private string cursor_for_handle(int handle, bool line_like) {
        if (handle == 8) return "grab";
        if (line_like) return "crosshair";
        switch (handle) {
            case 0:
            case 4: return "nwse-resize";
            case 2:
            case 6: return "nesw-resize";
            case 1:
            case 5: return "ns-resize";
            case 3:
            case 7: return "ew-resize";
            default: return "default";
        }
    }

    private void apply_resize(MarkItem item, double dx, double dy) {
        if (item.is_text_like()) return;

        if (item.type == "svg") {
            apply_svg_resize(item, dx, dy);
            return;
        }

        // 以按下位置为基准计算位移增量，避免点击手柄偏离中心时图形边缘跳动
        double mx = dx - resize_press_x;
        double my = dy - resize_press_y;

        if (item.is_line_like()) {
            if (resize_handle == 0) {
                item.x1 = resize_orig_x1 + mx;
                item.y1 = resize_orig_y1 + my;
            } else if (resize_handle == 1) {
                item.x2 = resize_orig_x2 + mx;
                item.y2 = resize_orig_y2 + my;
            }
            return;
        }

        double left = resize_orig_x;
        double top = resize_orig_y;
        double right = resize_orig_x + resize_orig_w;
        double bottom = resize_orig_y + resize_orig_h;

        switch (resize_handle) {
            case 0: left = Math.fmin(left + mx, right - MIN_SHAPE_SIZE); top = Math.fmin(top + my, bottom - MIN_SHAPE_SIZE); break;
            case 1: top = Math.fmin(top + my, bottom - MIN_SHAPE_SIZE); break;
            case 2: right = Math.fmax(right + mx, left + MIN_SHAPE_SIZE); top = Math.fmin(top + my, bottom - MIN_SHAPE_SIZE); break;
            case 3: right = Math.fmax(right + mx, left + MIN_SHAPE_SIZE); break;
            case 4: right = Math.fmax(right + mx, left + MIN_SHAPE_SIZE); bottom = Math.fmax(bottom + my, top + MIN_SHAPE_SIZE); break;
            case 5: bottom = Math.fmax(bottom + my, top + MIN_SHAPE_SIZE); break;
            case 6: left = Math.fmin(left + mx, right - MIN_SHAPE_SIZE); bottom = Math.fmax(bottom + my, top + MIN_SHAPE_SIZE); break;
            case 7: left = Math.fmin(left + mx, right - MIN_SHAPE_SIZE); break;
        }

        item.x = left;
        item.y = top;
        item.w = right - left;
        item.h = bottom - top;
    }

    // SVG 只允许四个角手柄等比缩放：对角锚点固定，宽高始终按原始比例同步变化。
    private void apply_svg_resize(MarkItem item, double px, double py) {
        double w0 = resize_orig_w;
        double h0 = resize_orig_h;
        double hw = w0 / 2.0;
        double hh = h0 / 2.0;
        double cx0 = resize_orig_x + hw;
        double cy0 = resize_orig_y + hh;
        double a = item.rotation * Math.PI / 180.0;
        double vx = px - cx0;
        double vy = py - cy0;
        double lx = vx * Math.cos(-a) - vy * Math.sin(-a);
        double ly = vx * Math.sin(-a) + vy * Math.cos(-a);

        double hx0 = hw, hy0 = hh;
        switch (resize_handle) {
            case 0: hx0 = -hw; hy0 = -hh; break;
            case 2: hx0 = hw;  hy0 = -hh; break;
            case 4: hx0 = hw;  hy0 = hh;  break;
            case 6: hx0 = -hw; hy0 = hh;  break;
        }
        double ax = -hx0;
        double ay = -hy0;

        // 指针在“锚点→原角手柄”方向上的投影比例，保持角手柄方向且严格不改变纵横比。
        double s = ((lx - ax) * (hx0 - ax) + (ly - ay) * (hy0 - ay)) / (w0 * w0 + h0 * h0);
        s = Math.fmax(MIN_SHAPE_SIZE / Math.fmin(w0, h0), s);
        double nw = w0 * s;
        double nh = h0 * s;
        double nlx = ax + (hx0 - ax) * s * 0.5;
        double nly = ay + (hy0 - ay) * s * 0.5;

        double wcx = cx0 + nlx * Math.cos(a) - nly * Math.sin(a);
        double wcy = cy0 + nlx * Math.sin(a) + nly * Math.cos(a);
        item.w = nw;
        item.h = nh;
        item.x = wcx - nw / 2.0;
        item.y = wcy - nh / 2.0;
    }

    // SVG 旋转始终锁定为 15° 整数倍。
    private static double compute_svg_rotation(double orig_angle, double start_rad, double cur_rad) {
        double next_angle = orig_angle + (cur_rad - start_rad) * 180.0 / Math.PI;
        next_angle = Math.round(next_angle / 15.0) * 15.0;
        while (next_angle > 180.0) next_angle -= 360.0;
        while (next_angle <= -180.0) next_angle += 360.0;
        return next_angle;
    }

    private void on_pressed(GestureClick click, int n_press, double x, double y) {
        grab_focus();
        pointer_x = x;
        pointer_y = y;
        pointer_valid = true;

        double dx = to_doc_x(x);
        double dy = to_doc_y(y);
        press_x = dx;
        press_y = dy;
        last_x = dx;
        last_y = dy;

        if (tool == Tool.SELECT) {
            int handle = hit_resize_handle(x, y);
            if (handle >= 0) {
                var sel = selected_item();
                if (sel != null && (!sel.is_text_like() || handle == 8)) {
                    var b = sel.bounds();
                    resize_orig_x = b[0];
                    resize_orig_y = b[1];
                    resize_orig_w = b[2];
                    resize_orig_h = b[3];
                    resize_orig_x1 = sel.x1;
                    resize_orig_y1 = sel.y1;
                    resize_orig_x2 = sel.x2;
                    resize_orig_y2 = sel.y2;
                    resize_press_x = press_x;
                    resize_press_y = press_y;
                    resize_handle = handle;
                    // SVG 的缩放/旋转不进入撤销栈。
                    if (sel.type != "svg") begin_interaction_snapshot();
                    if (handle == 8) {
                        rotating = true;
                        rotate_orig_angle = sel.rotation;
                        double cx = sel.x + sel.w * 0.5;
                        double cy = sel.y + sel.h * 0.5;
                        rotate_start_angle = Math.atan2(dy - cy, dx - cx);
                    } else {
                        resizing = true;
                    }
                    set_cursor_from_name(handle == 8 ? "grabbing" : cursor_for_handle(handle, sel.is_line_like()));
                    queue_draw();
                    return;
                }
            }

            var hit = hit_item(dx, dy);
            // 点击其它图形只切换选中目标；只有点击空白区域才清空选中
            foreach (var item in items) item.selected = false;
            if (hit != null) {
                hit.selected = true;
                if (hit.type != "svg") begin_interaction_snapshot();
                dragging = true;
            } else {
                // 空白处按住拖动 = 平移视图（画面跟随指针）
                panning = true;
                pan_press_x = x;
                pan_press_y = y;
                set_cursor_from_name("grabbing");
            }
            selection_changed.emit();
            if (hit != null && n_press == 2 && hit.type == "text") {
                edit_text_requested.emit();
            }
            queue_draw();
            return;
        }

        if (tool == Tool.TEXT) {
            if (n_press > 1) return;

            var item = new MarkItem("text");
            item.x = dx;
            item.y = dy;
            // 先通过 item_created 继承字体与阴影，再测量文字尺寸，保证外接框准确
            item_created.emit(item);
            item.measure_text(this);
            MarkItem[] next_items = items;
            push_undo_snapshot();
            next_items += item;
            items = next_items;
            finish_placement(item);
            edit_text_requested.emit();
            return;
        }

        if (tool == Tool.NUMBER) {
            // 单击放一个序号；双击的第二下不重复放置
            if (n_press > 1) return;
            int seq = next_sequence_number();
            if (seq == 0) {
                status_changed.emit(tr("序号最多 9 个（❶–❾），请先删除部分序号后再添加"));
                queue_draw();
                return;
            }

            var item = new MarkItem("number");
            item.text = sequence_text_for(seq);
            item_created.emit(item); // 继承文字工具的字体、颜色与阴影
            item.measure_text(this);
            // 序号以点击位置为中心落点，方便对准按钮/区域编号
            item.x = dx - item.w / 2.0;
            item.y = dy - item.h / 2.0;
            MarkItem[] next_items = items;
            push_undo_snapshot();
            next_items += item;
            items = next_items;
            finish_placement(item);
            status_changed.emit(tr("已放置序号 %s，已切回选择工具").printf(item.text));
            return;
        }

        draft = new MarkItem(tool_name());
        draft.set_bounds_from_press(dx, dy, dx, dy);
        // 草稿一创建就套用当前颜色，否则拖拽过程中预览是构造函数里的默认红
        item_created.emit(draft);
        queue_draw();
    }

    private void on_motion(EventControllerMotion motion, double x, double y) {
        pointer_x = x;
        pointer_y = y;
        pointer_valid = true;

        double dx = to_doc_x(x);
        double dy = to_doc_y(y);

        if (panning) {
            pan_x += x - pan_press_x;
            pan_y += y - pan_press_y;
            pan_press_x = x;
            pan_press_y = y;
            queue_draw();
            return;
        }

        if (rotating) {
            var sel = selected_item();
            if (sel != null) {
                double cx = sel.x + sel.w * 0.5;
                double cy = sel.y + sel.h * 0.5;
                double cur_angle = Math.atan2(dy - cy, dx - cx);
                sel.rotation = compute_svg_rotation(rotate_orig_angle, rotate_start_angle, cur_angle);
                modified.emit();
                queue_draw();
            }
            return;
        }

        if (resizing) {
            var sel = selected_item();
            if (sel != null && (Math.fabs(dx - last_x) > 0.0001 || Math.fabs(dy - last_y) > 0.0001)) {
                apply_resize(sel, dx, dy);
                last_x = dx;
                last_y = dy;
                if (sel.type != "svg") interaction_dirty = true;
                modified.emit();
                queue_draw();
            }
            return;
        }

        if (dragging) {
            var hit = selected_item();
            if (hit != null && (Math.fabs(dx - last_x) > 0.0001 || Math.fabs(dy - last_y) > 0.0001)) {
                hit.move(dx - last_x, dy - last_y);
                last_x = dx;
                last_y = dy;
                if (hit.type != "svg") interaction_dirty = true;
                modified.emit();
                queue_draw();
            }
            return;
        }

        if (draft != null) {
            draft.set_bounds_from_press(press_x, press_y, dx, dy);
            queue_draw();
        }

        if (tool == Tool.SELECT && !panning) {
            int handle = hit_resize_handle(x, y);
            if (handle >= 0) {
                var sel = selected_item();
                set_cursor_from_name(cursor_for_handle(handle, sel != null && sel.is_line_like()));            } else {
                set_cursor_from_name(null);
            }
        }
    }

    private void on_released(GestureClick click, int n_press, double x, double y) {
        finish_interaction_snapshot();
        if (rotating) {
            rotating = false;
            resize_handle = -1;
            set_cursor_from_name(null);
            selection_changed.emit();
            queue_draw();
            return;
        }
        if (resizing) {
            bool was_svg = selected_item() != null && selected_item().type == "svg";
            resizing = false;
            resize_handle = -1;
            set_cursor_from_name(null);
            if (!was_svg) status_changed.emit(tr("已调整图形大小"));
            if (was_svg) selection_changed.emit();
            queue_draw();
            return;
        }
        dragging = false;
        if (panning) {
            panning = false;
            set_cursor_from_name(null);
            return;
        }
        var finished = draft;
        if (finished == null) return;

        var b = finished.bounds();
        bool valid = b[2] >= 3 || b[3] >= 3;
        draft = null;
        if (valid) {
            push_undo_snapshot();
            MarkItem[] next_items = items;
            next_items += finished;
            items = next_items;
            finish_placement(finished);
        } else {
            queue_draw();
        }
    }

    // 所有放置工具共用的收尾：保持新对象选中、切回选择工具并同步工具栏，不清空选中状态
    private void finish_placement(MarkItem item) {
        foreach (var existing in items) existing.selected = false;
        item.selected = true;
        draft = null;
        tool = Tool.SELECT;
        tool_changed.emit(tool);
        selection_changed.emit();
        modified.emit();
        queue_draw();
    }

    private MarkItem? hit_item(double x, double y) {
        for (int i = items.length - 1; i >= 0; i--) {
            if (items[i].hit_test(x, y)) return items[i];
        }
        return null;
    }

    private string tool_name() {
        switch (tool) {
            case Tool.RECT: return "rect";
            case Tool.ELLIPSE: return "ellipse";
            case Tool.LINE: return "line";
            case Tool.ARROW: return "arrow";
            case Tool.MOSAIC: return "mosaic";
            default: return "rect";
        }
    }
}

public class MarkWindow : ApplicationWindow {
    private MarkCanvas canvas;
    private Box tool_box;
    private Button fill_button;
    private DrawingArea fill_swatch;
    private Popover fill_popover;
    private ColorChooserWidget fill_chooser;
    private Gtk.Scale fill_alpha_scale;
    private SpinButton fill_alpha_spin;
    private bool syncing_fill = false;
    // 文字与序号共用的字体/阴影样式模板：新建或选中文字类对象时同步更新
    private string current_text_font_desc = default_font_desc();
    private bool current_text_shadow = true;
    private double current_text_shadow_dx = 2;
    private double current_text_shadow_dy = 2;
    private double current_text_shadow_blur = 2;
    // 当前使用的描边/填充色：新图形继承这两个值，切换工具不会回到初始红
    private Gdk.RGBA current_stroke = { 0, 0, 0, 1 };
    private Gdk.RGBA current_fill = { 0, 0, 0, 0 };
    private ColorButton stroke_button;
    private Gtk.Scale width_scale;
    private Gtk.Scale corner_scale;
    private Gtk.Scale block_scale;
    private Button undo_button;
    private Button redo_button;
    private Label corner_label;
    private Label fill_label;
    private CheckButton shadow_check;
    private Gtk.Scale shadow_dx_scale;
    private Gtk.Scale shadow_dy_scale;
    private Gtk.Scale shadow_blur_scale;
    private Button font_button;
    private Label font_label;
    private FontDialog font_dialog;
    private TextView text_view;
    private ScrolledWindow text_scroll;
    private Label zoom_label;
    private ToggleButton[] tool_buttons = {};
    private Tool[] tool_values = {};
    private bool syncing_tools = false;
    private bool syncing_text = false;
    private bool text_focus_pending = false;
    private bool syncing_props = false;
    private uint property_undo_source = 0;
    private bool unsaved_changes = false;
    private bool allow_close = false;
    private bool close_prompt_open = false;
    private File? current_project_file = null;
    private Label title_label;
    private Label subtitle_label;

    public MarkWindow(Gtk.Application app) {
        Object(application: app);
        title = "Vector Mark";
        set_default_size(1080, 720);

        current_stroke.parse("#e53935");
        current_fill.parse("#1e88e533");

        canvas = new MarkCanvas();
        canvas.selection_changed.connect(sync_properties);
        canvas.modified.connect(mark_dirty);
        canvas.background_changed.connect(update_window_title);
        canvas.history_changed.connect(update_undo_redo_buttons);
        canvas.tool_changed.connect((t) => sync_tool_buttons(t));
        // 新建的图形直接继承当前颜色，而不是各类型构造里写死的红色
        canvas.item_created.connect((item) => {
            item.stroke = current_stroke;
            item.fill = current_fill;
            if (item.is_text_like()) {
                item.font_desc = current_text_font_desc;
                item.shadow = current_text_shadow;
                item.shadow_dx = current_text_shadow_dx;
                item.shadow_dy = current_text_shadow_dy;
                item.shadow_blur = current_text_shadow_blur;
            }
            canvas.queue_draw();
        });
        canvas.status_changed.connect((msg) => set_status(msg));
        canvas.edit_text_requested.connect(() => {
            text_view.grab_focus();
            var buf = text_view.buffer;
            TextIter start;
            TextIter end;
            buf.get_start_iter(out start);
            buf.get_end_iter(out end);
            buf.select_range(start, end);
            // 文字刚创建时窗口可能还没挂好，聚焦放到下一帧
            text_focus_pending = true;
        });
        canvas.zoom_changed.connect((value) => {
            zoom_label.set_text("%d%%".printf((int) Math.round(value * 100)));
        });

        var root = new Box(Orientation.VERTICAL, 0);
        root.append(build_body());
        set_child(root);
        set_titlebar(build_header());
        setup_file_drop();
        set_status(tr("准备就绪"));

        var key_controller = new Gtk.EventControllerKey();
        key_controller.key_pressed.connect(on_key_pressed);
        Widget widget = this;
        widget.add_controller(key_controller);

        sync_tool_buttons(Tool.SELECT);
        sync_properties();
        update_undo_redo_buttons();
        close_request.connect(() => on_close_request());
        update_window_title();
    }

    private Widget build_header() {
        var header = new HeaderBar();

        var open_image = new Button.from_icon_name("image-x-generic-symbolic");
        open_image.set_tooltip_text(tr("打开图片"));
        open_image.clicked.connect(open_image_dialog);
        header.pack_start(open_image);

        var open_project = new Button.from_icon_name("document-open-symbolic");
        open_project.set_tooltip_text(tr("打开工程"));
        open_project.clicked.connect(open_project_dialog);
        header.pack_start(open_project);

        var save_project = new Button.from_icon_name("document-save-symbolic");
        save_project.set_tooltip_text(tr("保存工程"));
        save_project.clicked.connect(save_project_dialog);
        header.pack_start(save_project);

        undo_button = new Button.from_icon_name("edit-undo-symbolic");
        undo_button.set_tooltip_text(tr("撤销（Ctrl+Z）"));
        undo_button.clicked.connect(trigger_undo);
        header.pack_start(undo_button);

        redo_button = new Button.from_icon_name("edit-redo-symbolic");
        redo_button.set_tooltip_text(tr("重做（Ctrl+Shift+Z / Ctrl+Y）"));
        redo_button.clicked.connect(trigger_redo);
        header.pack_start(redo_button);

        var export_png = new Button.from_icon_name("document-save-as-symbolic");
        export_png.set_tooltip_text(tr("导出 PNG"));
        export_png.clicked.connect(export_png_dialog);
        header.pack_end(export_png);

        // GTK4 HeaderBar 的 pack_end 后添加者排在左侧，因此导入按钮在导出 PNG 左边。
        var import_svg = new Button.from_icon_name("insert-image-symbolic");
        import_svg.set_tooltip_text(tr("导入 SVG"));
        import_svg.clicked.connect(import_svg_dialog);
        header.pack_end(import_svg);

        // 自定义标题区：主标题沿用 GTK 原生 title 粗体样式，副标题显示完整路径并整体垂直居中。
        var title_box = new Box(Orientation.VERTICAL, 0);
        title_box.halign = Align.CENTER;
        title_box.valign = Align.CENTER;
        title_label = new Label("Vector Mark");
        title_label.add_css_class("title");
        title_label.halign = Align.CENTER;
        title_label.valign = Align.CENTER;
        title_label.xalign = 0.5f;
        subtitle_label = new Label("");
        subtitle_label.add_css_class("subtitle");
        subtitle_label.add_css_class("dim-label");
        subtitle_label.halign = Align.CENTER;
        subtitle_label.valign = Align.CENTER;
        subtitle_label.xalign = 0.5f;
        subtitle_label.ellipsize = Pango.EllipsizeMode.MIDDLE;
        subtitle_label.max_width_chars = 64;
        subtitle_label.set_visible(false);
        title_box.append(title_label);
        title_box.append(subtitle_label);
        header.title_widget = title_box;

        return header;
    }

    private void setup_file_drop() {
        var drop_target = new DropTarget(typeof(GLib.File), Gdk.DragAction.COPY);
        drop_target.set_gtypes(new GLib.Type[] { typeof(Gdk.FileList), typeof(GLib.File), typeof(string) });
        drop_target.drop.connect((value, x, y) => {
            GLib.File[] files = {};
            if (value.holds(typeof(Gdk.FileList))) {
                var fl = (Gdk.FileList) value.get_boxed();
                if (fl != null) foreach (var f in fl.get_files()) if (f != null) files += f;
            } else if (value.holds(typeof(string))) {
                string? text = value.get_string();
                if (text != null) {
                    foreach (var line in text.split("\n")) {
                        string uri = line.strip();
                        if (uri.has_prefix("file://")) files += GLib.File.new_for_uri(uri);
                    }
                }
            } else {
                var file = value.get_object() as GLib.File;
                if (file != null) files += file;
            }
            if (files.length == 0) return false;
            return handle_dropped_files(files);
        });
        Widget drop_host = this;
        drop_host.add_controller(drop_target);
    }

    // 拖放入口：SVG 作为矢量图形导入；其它可解码图片替换底图且保留已放置图形。
    public bool handle_dropped_files(GLib.File[] files) {
        bool any_ok = false;
        string last_error = "";
        foreach (var file in files) {
            if (file == null) continue;
            string base_name = file.get_basename() ?? "";
            bool is_svg = base_name.down().has_suffix(".svg");
            if (!is_svg) {
                try {
                    var info = file.query_info("standard::content-type", FileQueryInfoFlags.NONE, null);
                    string ct = info.get_content_type() ?? "";
                    if (ct == "image/svg+xml") is_svg = true;
                } catch (Error e) {
                    // 内容类型查询失败时仍按位图尝试打开，由 Pixbuf 给出结果。
                }
            }

            try {
                if (is_svg) {
                    canvas.import_svg(file);
                } else {
                    canvas.replace_background(file);
                }
                any_ok = true;
            } catch (Error e) {
                last_error = e.message;
            }
        }

        if (last_error != "") {
            set_status(tr("无法打开文件：%s").printf(last_error));
            var err = new Gtk.AlertDialog("%s", tr("无法打开文件：%s").printf(last_error));
            err.detail = last_error;
            err.buttons = { tr("确定") };
            err.cancel_button = 0;
            err.default_button = 0;
            err.show(this);
        } else if (any_ok) {
            update_window_title();
        }
        return any_ok;
    }

    internal string background_subtitle { get { return subtitle_label != null ? subtitle_label.get_text() : ""; } }
    internal int annotation_count { get { return canvas != null ? canvas.items.length : 0; } }
    internal void add_test_rect() {
        var item = new MarkItem("rect");
        item.x = 10; item.y = 12; item.w = 20; item.h = 15;
        MarkItem[] next = canvas.items;
        next += item;
        canvas.items = next;
    }

    private Widget build_body() {
        var body = new Box(Orientation.HORIZONTAL, 8);

        tool_box = new Box(Orientation.VERTICAL, 6);
        tool_box.margin_start = 8;
        tool_box.margin_top = 8;
        tool_box.margin_bottom = 8;
        body.append(tool_box);

        add_tool_button(Tool.SELECT, tr("选择"));
        add_tool_button(Tool.RECT, tr("矩形"));
        add_tool_button(Tool.ELLIPSE, tr("椭圆"));
        add_tool_button(Tool.LINE, tr("直线"));
        add_tool_button(Tool.ARROW, tr("箭头"));
        add_tool_button(Tool.TEXT, tr("文字"));
        add_tool_button(Tool.NUMBER, tr("序号"));
        add_tool_button(Tool.MOSAIC, tr("马赛克"));

        tool_box.append(new Separator(Orientation.HORIZONTAL));
        build_zoom_box(tool_box);

        // 画布直接铺满可视区，缩放/平移由 MarkCanvas 自己用 zoom + pan 处理，
        // 不再依赖 ScrolledWindow（子控件小于视口时会被拉伸，尺寸与滚动条都不可靠）。
        body.append(canvas);

        body.append(build_properties());
        return body;
    }

    // 数值调整滑块：整数值、数值显示在滑块右侧同一行，可横向扩展占满行尾
    private Gtk.Scale make_prop_scale(double min_v, double max_v, double initial) {
        var s = new Gtk.Scale.with_range(Orientation.HORIZONTAL, min_v, max_v, 1);
        s.adjustment.step_increment = 1;
        s.adjustment.page_increment = 1;
        s.digits = 0; // 整数显示并吸附到整数档位，保证步进严格为 1
        s.draw_value = true;
        s.value_pos = PositionType.RIGHT;
        s.hexpand = true;
        s.width_request = 88;
        // Gtk.Scale 的 digits=0 只取整显示、不取整内部值；这里把数值本身吸附到整数档位（严格步进 1）
        s.value_changed.connect(() => {
            double v = s.get_value();
            double snapped = Math.round(v);
            if (Math.fabs(v - snapped) > 1e-6) s.set_value(snapped);
        });
        s.set_value(initial);
        return s;
    }

    private Gtk.Grid props_grid;
    private int props_grid_rows = 0;

    // 紧凑属性行统一放进两列 Grid：左列文字、右列控件，保证所有控件列宽完全一致（含两个颜色按钮）
    private Label add_inline_prop_row(Box props, string title, Widget control, bool expand_label = true) {
        var label = new Label(title);
        label.xalign = 0;
        label.valign = Align.CENTER;
        label.hexpand = false;
        control.halign = Align.FILL;
        control.hexpand = true;
        control.valign = Align.CENTER;
        props_grid.attach(label, 0, props_grid_rows, 1, 1);
        props_grid.attach(control, 1, props_grid_rows, 1, 1);
        props_grid_rows++;
        return label;
    }

    private Widget build_properties() {
        var props = new Box(Orientation.VERTICAL, 4);
        props.margin_end = 8;
        props.margin_top = 8;
        props.margin_bottom = 8;

        props_grid = new Gtk.Grid();
        props_grid.column_spacing = 6;
        props_grid.row_spacing = 4;
        props_grid.hexpand = true;
        props.append(props_grid);

        // 填充色：弹出的 popover 里放系统自带的 GtkColorChooserWidget（show_editor +
        // use_alpha 打开取色器和 alpha 通道），下方自己补一条“不透明度 %”滑块 + 数字输入。
        // 用 Gtk.ColorDialog 不行：它在 4.24 里只显示调色板，show_editor 是关的，没有 alpha。
        fill_chooser = new ColorChooserWidget();
        fill_chooser.show_editor = true;
        fill_chooser.use_alpha = true;
        fill_chooser.width_request = 320;
        fill_chooser.height_request = 360;
        // 取色器本身的改动（选色/拖 alpha 通道）
        fill_chooser.notify["rgba"].connect(() => on_chooser_rgba());

        fill_alpha_scale = new Gtk.Scale.with_range(Orientation.HORIZONTAL, 0, 100, 1);
        fill_alpha_scale.draw_value = false;
        fill_alpha_scale.hexpand = true;

        fill_alpha_spin = new SpinButton.with_range(0, 100, 1);
        fill_alpha_spin.value = 20;

        var alpha_row = new Box(Orientation.HORIZONTAL, 6);
        alpha_row.margin_start = 8;
        alpha_row.margin_end = 8;
        alpha_row.margin_top = 4;
        alpha_row.margin_bottom = 8;
        alpha_row.append(new Label(tr("不透明度")));
        alpha_row.append(fill_alpha_scale);
        alpha_row.append(fill_alpha_spin);
        alpha_row.append(new Label("%"));

        var pop_box = new Box(Orientation.VERTICAL, 0);
        pop_box.append(fill_chooser);
        pop_box.append(new Separator(Orientation.HORIZONTAL));
        pop_box.append(alpha_row);

        fill_popover = new Popover();
        fill_popover.set_child(pop_box);

        fill_swatch = new DrawingArea();
        fill_swatch.set_content_width(38);
        fill_swatch.set_content_height(18);
        fill_swatch.halign = Align.CENTER;
        fill_swatch.set_draw_func(draw_fill_swatch);

        fill_button = new Button();
        fill_button.set_child(fill_swatch);
        fill_button.width_request = 112;
        fill_button.hexpand = false;
        fill_button.set_tooltip_text(tr("填充色（可调不透明度）"));
        fill_button.clicked.connect(() => open_fill_popover());

        fill_popover.set_parent(fill_button);
        fill_alpha_scale.value_changed.connect(() => on_fill_alpha(fill_alpha_scale.get_value()));
        fill_alpha_spin.value_changed.connect(() => on_fill_alpha(fill_alpha_spin.value));

        fill_label = add_inline_prop_row(props, tr("填充色"), fill_button, true);

        stroke_button = new ColorButton();
        stroke_button.use_alpha = true;
        stroke_button.width_request = 112;
        stroke_button.hexpand = false;
        stroke_button.color_set.connect(() => apply_stroke());
        add_inline_prop_row(props, tr("描边色"), stroke_button, true);

        width_scale = make_prop_scale(1, 30, 5);
        width_scale.value_changed.connect(() => apply_width());
        add_inline_prop_row(props, tr("线宽"), width_scale, false);

        corner_scale = make_prop_scale(0, 9, 2);
        corner_scale.set_tooltip_text(tr("方框圆角档位（0–9，0 为直角，内部圆角半径 = 档位 × 10 像素）"));
        corner_scale.value_changed.connect(() => apply_corner_radius());
        corner_label = add_inline_prop_row(props, tr("圆角"), corner_scale, false);

        block_scale = make_prop_scale(2, 50, 12);
        block_scale.set_tooltip_text(tr("马赛克颗粒边长（像素）"));
        block_scale.value_changed.connect(() => apply_block_size());
        var block_label = add_inline_prop_row(props, tr("颗粒大小"), block_scale, false);
        block_label.set_tooltip_text(tr("马赛克颗粒边长（像素）"));

        shadow_check = new CheckButton();
        shadow_check.set_tooltip_text(tr("启用阴影"));
        shadow_check.toggled.connect(() => apply_shadow());
        add_inline_prop_row(props, tr("阴影"), shadow_check, false);

        shadow_dx_scale = make_prop_scale(-SHADOW_MAX_OFFSET, SHADOW_MAX_OFFSET, 2);
        shadow_dx_scale.set_tooltip_text(tr("阴影偏移 X"));
        shadow_dx_scale.value_changed.connect(() => apply_shadow());
        shadow_dy_scale = make_prop_scale(-SHADOW_MAX_OFFSET, SHADOW_MAX_OFFSET, 2);
        shadow_dy_scale.set_tooltip_text(tr("阴影偏移 Y"));
        shadow_dy_scale.value_changed.connect(() => apply_shadow());

        var sx_label = add_inline_prop_row(props, tr("阴影 X"), shadow_dx_scale, false);
        sx_label.set_tooltip_text(tr("阴影偏移 X"));
        var sy_label = add_inline_prop_row(props, tr("阴影 Y"), shadow_dy_scale, false);
        sy_label.set_tooltip_text(tr("阴影偏移 Y"));

        shadow_blur_scale = make_prop_scale(0, SHADOW_MAX_BLUR, 2);
        shadow_blur_scale.set_tooltip_text(tr("阴影模糊半径"));
        shadow_blur_scale.value_changed.connect(() => apply_shadow());
        var sb_label = add_inline_prop_row(props, tr("模糊"), shadow_blur_scale, false);
        sb_label.set_tooltip_text(tr("阴影模糊"));

        // 不再用 Gtk.FontButton：4.24 里它包着 FontDialogButton，打开的选择器里字体列表是空的
        // （实测 ListView model=0）。改成普通按钮 + Gtk.FontDialog.choose_font()，走系统选择器，
        // 列表能正常列出 250+ 个字体族。
        font_dialog = new FontDialog();
        font_label = new Label(tr("选择字体"));
        font_label.ellipsize = EllipsizeMode.END;
        font_label.width_chars = 8;
        font_label.xalign = 0;

        font_button = new Button();
        font_button.set_child(font_label);
        font_button.clicked.connect(() => pick_font());
        props.append(new Label(tr("字体")));
        props.append(font_button);

        // 多行输入：Entry 不允许换行，改用 TextView + ScrolledWindow，
        // 高度固定为 4 行，内容多时自己滚动；换行符直接进 item.text，绘制由 Pango 处理多行。
        text_view = new TextView();
        text_view.set_wrap_mode(Gtk.WrapMode.NONE);
        text_view.buffer.changed.connect(() => apply_text());
        text_scroll = new ScrolledWindow();
        text_scroll.set_child(text_view);
        text_scroll.set_policy(PolicyType.AUTOMATIC, PolicyType.AUTOMATIC);
        text_scroll.has_frame = true;
        var line_probe = text_view.create_pango_layout(null);
        line_probe.set_text("X\nX\nX\nX", -1);
        int probe_w, four_lines_h;
        line_probe.get_pixel_size(out probe_w, out four_lines_h);
        text_scroll.height_request = four_lines_h + 10;
        props.append(new Label(tr("文字内容")));
        props.append(text_scroll);

        // 必须在所有子控件 append 完之后再设定宽度：先设再 append 会触发 GTK 初始高度协商，
        // 把横向多余宽度错误地分给非扩展的右侧栏（实测 props 被分到 592px，画布只剩 416px）。
        props.hexpand = false;
        props.width_request = 176;
        return props;
    }

    private bool on_key_pressed(uint keyval, uint keycode, ModifierType state) {
        var focus = get_focus();
        if (focus is Editable) return false;

        if ((state & ModifierType.CONTROL_MASK) != 0) {
            bool shift = (state & ModifierType.SHIFT_MASK) != 0;
            if (!shift && (keyval == Gdk.Key.z || keyval == Gdk.Key.Z)) {
                trigger_undo();
                return true;
            }
            if (keyval == Gdk.Key.y || keyval == Gdk.Key.Y ||
                (shift && (keyval == Gdk.Key.z || keyval == Gdk.Key.Z))) {
                trigger_redo();
                return true;
            }
            if (keyval == Gdk.Key.s) {
                save_current_project();
                return true;
            }
            if (keyval == Gdk.Key.q) {
                close(); // 走 close_request 的未保存提示
                return true;
            }
            if (keyval == Gdk.Key.plus || keyval == Gdk.Key.equal) {
                canvas.zoom_by(1.25);
                return true;
            }
            if (keyval == Gdk.Key.minus) {
                canvas.zoom_by(1.0 / 1.25);
                return true;
            }
            if (keyval == Gdk.Key.@0) {
                canvas.zoom_reset();
                return true;
            }
        }

        switch (keyval) {
            case Gdk.Key.Delete:
            case Gdk.Key.BackSpace:
                canvas.delete_selected();
                return true;
            case Gdk.Key.Escape:
                // Esc 只取消未完成的草稿，不再清空已有选中
                canvas.cancel_draft();
                return true;
            default:
                return false;
        }
    }

    private void add_tool_button(Tool tool, string tooltip) {
        var button = new ToggleButton();
        button.set_child(tool_icon(tool));
        button.set_tooltip_text(tooltip);
        button.set_size_request(36, 36);
        button.toggled.connect(() => {
            if (syncing_tools) return;
            if (!button.active) {
                if (canvas.tool == tool) sync_tool_buttons(tool);
                return;
            }
            canvas.tool = tool;
            sync_tool_buttons(tool);
            // 切到非选择工具时取消选中，避免残留无法调整的虚框与缩放手柄
            if (tool != Tool.SELECT) canvas.clear_selection();
            canvas.queue_draw();
        });
        tool_box.append(button);
        tool_buttons += button;
        tool_values += tool;
    }

    private Widget tool_icon(Tool tool) {
        var area = new DrawingArea();
        area.set_content_width(20);
        area.set_content_height(20);
        // 按钮内容区比 20x20 大，不居中就会被画在左上角，看起来偏上偏左
        area.halign = Align.CENTER;
        area.valign = Align.CENTER;
        area.set_draw_func((widget, cr, w, h) => {
            double icon_scale = Math.fmin(w / 20.0, h / 20.0);
            if (icon_scale <= 0.01) icon_scale = 1.0;
            cr.translate((w - 20.0 * icon_scale) / 2.0, (h - 20.0 * icon_scale) / 2.0);
            cr.scale(icon_scale, icon_scale);

            var col = widget.get_color();
            cr.set_source_rgba(col.red, col.green, col.blue, col.alpha);
            cr.set_line_width(1.6);
            cr.set_line_cap(Cairo.LineCap.ROUND);
            cr.set_line_join(Cairo.LineJoin.ROUND);

            switch (tool) {
            case Tool.SELECT:
                cr.move_to(6.0, 3.5);
                cr.line_to(6.0, 16.0);
                cr.line_to(9.3, 12.7);
                cr.line_to(11.4, 17.0);
                cr.line_to(13.2, 16.1);
                cr.line_to(11.1, 11.9);
                cr.line_to(15.5, 11.4);
                cr.close_path();
                cr.fill();
                break;
            case Tool.RECT:
                cr.rectangle(3.5, 4.5, 13.0, 11.0);
                cr.stroke();
                break;
            case Tool.ELLIPSE:
                cr.save();
                cr.translate(10.0, 10.0);
                cr.scale(6.5, 4.8);
                cr.arc(0, 0, 1, 0, 2 * Math.PI);
                cr.restore();
                cr.stroke();
                break;
            case Tool.LINE:
                cr.move_to(4.0, 16.0);
                cr.line_to(16.0, 4.0);
                cr.stroke();
                break;
            case Tool.ARROW:
                cr.move_to(4.0, 16.0);
                cr.line_to(13.4, 6.6);
                cr.stroke();
                cr.move_to(16.0, 4.0);
                cr.line_to(13.6, 10.1);
                cr.line_to(9.9, 6.4);
                cr.close_path();
                cr.fill();
                break;
            case Tool.TEXT:
                var layout = widget.create_pango_layout("T");
                layout.set_font_description(FontDescription.from_string("Sans Bold 12"));
                int tw, th;
                layout.get_size(out tw, out th);
                cr.move_to((20.0 - tw / Pango.SCALE) / 2.0,
                           (20.0 - th / Pango.SCALE) / 2.0);
                Pango.cairo_show_layout(cr, layout);
                break;
            case Tool.NUMBER:
                var seq_layout = widget.create_pango_layout("❶");
                seq_layout.set_font_description(FontDescription.from_string("Sans 12"));
                int sw, sh;
                seq_layout.get_size(out sw, out sh);
                cr.move_to((20.0 - sw / Pango.SCALE) / 2.0,
                           (20.0 - sh / Pango.SCALE) / 2.0);
                Pango.cairo_show_layout(cr, seq_layout);
                break;
            case Tool.MOSAIC:
                for (int row = 0; row < 4; row++) {
                    for (int col_idx = 0; col_idx < 4; col_idx++) {
                        if ((row + col_idx) % 2 == 0) {
                            cr.rectangle(3.0 + col_idx * 3.5, 3.0 + row * 3.5, 3.5, 3.5);
                            cr.fill();
                        }
                    }
                }
                cr.set_line_width(1.2);
                cr.rectangle(3.0, 3.0, 14.0, 14.0);
                cr.stroke();
                break;
            }
        });
        return area;
    }

    private void build_zoom_box(Box box) {
        var zoom_in = new Button.from_icon_name("zoom-in-symbolic");
        zoom_in.set_tooltip_text(tr("放大（滚轮上滚）"));
        zoom_in.clicked.connect(() => {
            sync_tool_buttons(Tool.SELECT);
            canvas.zoom_by(1.25);
        });
        box.append(zoom_in);

        zoom_label = new Label("100%");
        zoom_label.add_css_class("dim-label");
        zoom_label.set_tooltip_text(tr("滚轮缩放，中键拖动平移"));
        box.append(zoom_label);

        var zoom_out = new Button.from_icon_name("zoom-out-symbolic");
        zoom_out.set_tooltip_text(tr("缩小（滚轮下滚）"));
        zoom_out.clicked.connect(() => {
            sync_tool_buttons(Tool.SELECT);
            canvas.zoom_by(1.0 / 1.25);
        });
        box.append(zoom_out);

        var zoom_fit = new Button.from_icon_name("zoom-fit-best-symbolic");
        zoom_fit.set_tooltip_text(tr("适应窗口"));
        zoom_fit.clicked.connect(() => {
            sync_tool_buttons(Tool.SELECT);
            canvas.zoom_fit();
        });
        box.append(zoom_fit);

        var zoom_reset = new Button.from_icon_name("zoom-original-symbolic");
        zoom_reset.set_tooltip_text(tr("恢复 100%"));
        zoom_reset.clicked.connect(() => {
            sync_tool_buttons(Tool.SELECT);
            canvas.zoom_reset();
        });
        box.append(zoom_reset);
    }

    private void sync_tool_buttons(Tool tool) {
        syncing_tools = true;
        for (int i = 0; i < tool_buttons.length; i++) {
            tool_buttons[i].active = tool_values[i] == tool;
        }
        syncing_tools = false;
        canvas.tool = tool;
    }

    // 提示统一输出到标准输出（CLI），不再占用窗口底部提示栏。
    private void set_status(string msg) {
        stdout.printf("====> %s\n", repair_text(msg));
        stdout.flush();
    }

    private void sync_properties() {
        cancel_property_undo_timer();
        var item = canvas.selected_item();
        bool has_item = item != null;
        bool is_text_like_item = item != null && item.is_text_like();
        bool is_plain_text = item != null && item.type == "text";
        bool is_mosaic_item = item != null && item.type == "mosaic";
        bool is_svg_item = item != null && item.type == "svg";

        // 填充只对面型（方框/椭圆）有意义；马赛克和 SVG 不开放描边/线宽/阴影。
        bool can_fill = item != null && (item.type == "rect" || item.type == "ellipse");
        fill_button.sensitive = can_fill;
        fill_label.sensitive = can_fill;
        stroke_button.sensitive = has_item && !is_mosaic_item && !is_svg_item;
        width_scale.sensitive = has_item && !is_text_like_item && !is_mosaic_item && !is_svg_item;
        bool can_corner = item != null && item.type == "rect";
        corner_scale.sensitive = can_corner;
        corner_label.sensitive = can_corner;
        shadow_check.sensitive = has_item && !is_mosaic_item && !is_svg_item;
        block_scale.sensitive = is_mosaic_item;
        font_button.sensitive = is_text_like_item;
        text_scroll.sensitive = is_plain_text;

        if (item == null) {
            // 选中了文字/序号/马赛克工具但尚未放置对象时，线宽同样禁用
            width_scale.sensitive = canvas.tool != Tool.TEXT && canvas.tool != Tool.NUMBER && canvas.tool != Tool.MOSAIC;
            shadow_dx_scale.sensitive = false;
            shadow_dy_scale.sensitive = false;
            shadow_blur_scale.sensitive = false;
            update_font_label();
            return;
        }

        // 选中任意文字或序号时，其字体与阴影成为下一次放置文字/序号的继承模板
        if (is_text_like_item) {
            current_text_font_desc = item.font_desc;
            current_text_shadow = item.shadow;
            current_text_shadow_dx = item.shadow_dx;
            current_text_shadow_dy = item.shadow_dy;
            current_text_shadow_blur = item.shadow_blur;
        }

        syncing_props = true;
        current_fill = item.fill;
        fill_swatch.queue_draw();
        if (fill_popover.get_visible()) set_fill_widgets(item.fill);
        stroke_button.rgba = item.stroke;
        current_stroke = item.stroke;
        width_scale.set_value(item.line_width);
        corner_scale.set_value(item.corner_radius / 10.0);
        block_scale.set_value(item.block_size);
        shadow_check.active = item.shadow;
        shadow_dx_scale.set_value(item.shadow_dx);
        shadow_dy_scale.set_value(item.shadow_dy);
        shadow_blur_scale.set_value(item.shadow_blur);
        shadow_dx_scale.sensitive = item.shadow && !is_mosaic_item && !is_svg_item;
        shadow_dy_scale.sensitive = item.shadow && !is_mosaic_item && !is_svg_item;
        shadow_blur_scale.sensitive = item.shadow && !is_mosaic_item && !is_svg_item;
        syncing_props = false;
        update_font_label();
        syncing_text = true;
        text_view.buffer.text = item.text;
        syncing_text = false;
    }

    private void apply_shadow() {
        if (syncing_props) return;
        var item = canvas.selected_item();
        if (item == null) return;
        record_property_undo();
        item.shadow = shadow_check.active;
        item.shadow_dx = Math.round(shadow_dx_scale.get_value());
        item.shadow_dy = Math.round(shadow_dy_scale.get_value());
        item.shadow_blur = Math.round(shadow_blur_scale.get_value());
        shadow_dx_scale.sensitive = item.shadow;
        shadow_dy_scale.sensitive = item.shadow;
        shadow_blur_scale.sensitive = item.shadow;
        if (item.is_text_like()) {
            current_text_shadow = item.shadow;
            current_text_shadow_dx = item.shadow_dx;
            current_text_shadow_dy = item.shadow_dy;
            current_text_shadow_blur = item.shadow_blur;
        }
        canvas.queue_draw();
        mark_dirty();
    }

    private void draw_fill_swatch(DrawingArea area, Cairo.Context cr, int width, int height) {
        double cell = 6;
        for (int yy = 0; yy * cell < height; yy++) {
            for (int xx = 0; xx * cell < width; xx++) {
                bool dark = ((xx + yy) % 2) == 0;
                cr.set_source_rgb(dark ? 0.62 : 0.85, dark ? 0.62 : 0.85, dark ? 0.62 : 0.85);
                cr.rectangle(xx * cell, yy * cell, cell, cell);
                cr.fill();
            }
        }
        cr.set_source_rgba(current_fill.red, current_fill.green, current_fill.blue, current_fill.alpha);
        cr.rectangle(0, 0, width, height);
        cr.fill();
        cr.set_source_rgba(0.0, 0.0, 0.0, 0.28);
        cr.set_line_width(1);
        cr.rectangle(0.5, 0.5, width - 1, height - 1);
        cr.stroke();
    }

    // 把颜色写进当前选中图形（没有选中就只记成“下次用的颜色”）
    private void push_fill(Gdk.RGBA rgba) {
        current_fill = rgba;
        var item = canvas.selected_item();
        if (item != null) {
            record_property_undo();
            item.fill = rgba;
            mark_dirty();
            canvas.queue_draw();
        }
        fill_swatch.queue_draw();
    }

    private void set_fill_widgets(Gdk.RGBA rgba) {
        syncing_fill = true;
        fill_chooser.rgba = rgba;
        fill_alpha_scale.set_value((double) rgba.alpha * 100);
        fill_alpha_spin.value = Math.round(rgba.alpha * 100);
        syncing_fill = false;
    }

    private void open_fill_popover() {
        if (fill_popover.get_visible()) {
            fill_popover.popdown();
            return;
        }
        var item = canvas.selected_item();
        var initial = item != null ? item.fill : current_fill;
        set_fill_widgets(initial);
        fill_popover.popup();
    }

    private void on_chooser_rgba() {
        if (syncing_fill) return;
        var rgba = fill_chooser.rgba;
        syncing_fill = true;
        fill_alpha_scale.set_value((double) rgba.alpha * 100);
        fill_alpha_spin.value = Math.round(rgba.alpha * 100);
        syncing_fill = false;
        push_fill(rgba);
    }

    private void on_fill_alpha(double percent) {
        if (syncing_fill) return;
        if (percent < 0) percent = 0;
        if (percent > 100) percent = 100;

        var rgba = fill_chooser.rgba;
        rgba.alpha = (float)(percent / 100.0);

        syncing_fill = true;
        fill_chooser.rgba = rgba;
        fill_alpha_scale.set_value(percent);
        fill_alpha_spin.value = Math.round(percent);
        syncing_fill = false;

        push_fill(rgba);
    }

    private void apply_stroke() {
        if (syncing_props) return;
        var item = canvas.selected_item();
        if (item == null) return;
        record_property_undo();
        item.stroke = stroke_button.rgba;
        current_stroke = item.stroke;
        mark_dirty();
        canvas.queue_draw();
    }

    private void apply_width() {
        if (syncing_props) return;
        var item = canvas.selected_item();
        if (item == null || item.is_text_like()) return;
        record_property_undo();
        item.line_width = Math.round(width_scale.get_value());
        mark_dirty();
        canvas.queue_draw();
    }

    private void apply_corner_radius() {
        if (syncing_props) return;
        var item = canvas.selected_item();
        if (item == null || item.type != "rect") return;
        record_property_undo();
        item.corner_radius = Math.round(corner_scale.get_value()) * 10;
        mark_dirty();
        canvas.queue_draw();
    }

    private void apply_block_size() {
        if (syncing_props) return;
        var item = canvas.selected_item();
        if (item == null || item.type != "mosaic") return;
        record_property_undo();
        item.block_size = Math.round(block_scale.get_value());
        mark_dirty();
        canvas.queue_draw();
    }

    // 滑块拖动、取色与连续输入合并为一个撤销步骤：第一次修改前存快照，停止操作后结束合并。
    private void record_property_undo() {
        if (property_undo_source != 0) {
            GLib.Source.remove(property_undo_source);
        } else {
            canvas.push_undo_snapshot();
        }
        property_undo_source = GLib.Timeout.add(450, () => {
            property_undo_source = 0;
            return false;
        });
    }

    private void cancel_property_undo_timer() {
        if (property_undo_source != 0) {
            GLib.Source.remove(property_undo_source);
            property_undo_source = 0;
        }
    }

    private void update_undo_redo_buttons() {
        if (undo_button == null || redo_button == null) return;
        undo_button.sensitive = canvas.can_undo();
        redo_button.sensitive = canvas.can_redo();
    }

    private void trigger_undo() {
        cancel_property_undo_timer();
        canvas.undo();
        update_undo_redo_buttons();
    }

    private void trigger_redo() {
        cancel_property_undo_timer();
        canvas.redo();
        update_undo_redo_buttons();
    }

    private void update_font_label() {
        var item = canvas.selected_item();
        if (item == null || !item.is_text_like()) {
            font_label.set_text(tr("选择字体"));
            return;
        }
        font_label.set_text(normalize_font(item.font_desc));
    }

    private void pick_font() {
        var item = canvas.selected_item();
        if (item == null || !item.is_text_like()) return;
        var target_id = item.id;
        var parent = get_root() as Window;
        var initial = FontDescription.from_string(normalize_font(item.font_desc));

        font_dialog.choose_font.begin(parent, initial, null, (obj, res) => {
            try {
                var desc = font_dialog.choose_font.end(res);
                if (desc == null) return;
                var target = canvas.selected_item();
                if (target == null || target.id != target_id) return;
                record_property_undo();
                target.font_desc = normalize_font(desc.to_string());
                current_text_font_desc = target.font_desc;
                target.measure_text(canvas);
                update_font_label();
                mark_dirty();
                canvas.queue_draw();
            } catch (Error e) {
                // 用户取消
            }
        });
    }

    private void apply_text() {
        if (syncing_text) return;
        var item = canvas.selected_item();
        if (item == null || item.type != "text") return;

        // GtkTextBuffer 的文本总是以 \n 结尾，取内容时去掉这个不可见尾换行
        var raw = text_view.buffer.text;
        if (raw.has_suffix("\n")) raw = raw.substring(0, raw.length - 1);

        var fixed = repair_text(raw);
        if (fixed != item.text) record_property_undo();
        item.text = fixed;
        if (fixed != raw) {
            syncing_text = true;
            text_view.buffer.text = fixed;
            TextIter tail;
            text_view.buffer.get_end_iter(out tail);
            text_view.buffer.place_cursor(tail);
            syncing_text = false;
        }
        item.measure_text(canvas);
        mark_dirty();
        canvas.queue_draw();
    }

    private FileFilter image_filter() {
        var filter = new FileFilter();
        filter.name = tr("图片");
        filter.add_pixbuf_formats();
        return filter;
    }

    private FileFilter project_filter() {
        var filter = new FileFilter();
        filter.name = tr("Vector Mark 工程");
        filter.add_pattern("*.vmark");
        return filter;
    }

    private void open_image_dialog() {
        var dialog = new FileChooserNative(tr("打开图片"), this, FileChooserAction.OPEN, tr("打开"), tr("取消"));
        dialog.set_filter(image_filter());
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.load_background(file);
                        current_project_file = null;
                        mark_clean();
                    } catch (Error e) {
                        set_status(tr("打开图片失败：%s").printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void open_project_dialog() {
        var dialog = new FileChooserNative(tr("打开工程"), this, FileChooserAction.OPEN, tr("打开"), tr("取消"));
        dialog.set_filter(project_filter());
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.load_project(file);
                        current_project_file = file;
                        mark_clean();
                    } catch (Error e) {
                        set_status(tr("打开工程失败：%s").printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    // ===== 未保存提示与关闭流程（标准 GTK4 Gtk.AlertDialog）=====
    private void mark_dirty() {
        unsaved_changes = true;
        update_window_title();
    }

    private void mark_clean() {
        unsaved_changes = false;
        update_window_title();
    }

    internal static string format_background_path(string path) {
        string home = Environment.get_home_dir();
        if (path == home) return "~";
        if (home != "" && path.has_prefix(home + "/")) return "~" + path.substring(home.length);
        return path;
    }

    private void update_window_title() {
        string base_title = unsaved_changes ? "Vector Mark *" : "Vector Mark";
        title = base_title;
        if (title_label != null) title_label.set_text(base_title);
        if (subtitle_label != null) {
            if (canvas != null && canvas.background_path != null && canvas.background_path != "") {
                subtitle_label.set_text(format_background_path(canvas.background_path));
                subtitle_label.set_tooltip_text(canvas.background_path);
                subtitle_label.set_visible(true);
            } else {
                subtitle_label.set_text("");
                subtitle_label.set_tooltip_text(null);
                subtitle_label.set_visible(false);
            }
        }
    }

    // close_request 返回 true 表示拦截本次关闭，待对话框结果再决定是否 close()
    private bool on_close_request() {
        if (allow_close || !unsaved_changes) return false;
        if (!close_prompt_open) {
            close_prompt_open = true;
            var dlg = new Gtk.AlertDialog("%s", tr("保存更改？"));
            dlg.detail = tr("当前工程有尚未保存的修改，退出前要先保存吗？");
            dlg.buttons = { tr("取消"), tr("不保存"), tr("保存") };
            dlg.cancel_button = 0;  // Esc / 点关闭图标 = 取消退出，留在窗口
            dlg.default_button = 2; // Enter = 默认保存
            dlg.modal = true;
            dlg.choose.begin(this, null, (obj, res) => {
                int idx = 0;
                try {
                    idx = dlg.choose.end(res);
                } catch (Error e) {
                    idx = 0; // 对话框被外部关闭视同取消
                }
                close_prompt_open = false;
                handle_close_prompt_choice(idx);
            });
        }
        return true;
    }

    private void handle_close_prompt_choice(int idx) {
        if (idx == 1) { // 不保存：放弃修改并退出
            mark_clean();
            allow_close = true;
            close();
        } else if (idx == 2) { // 保存成功后退出
            save_then_close();
        }
        // idx == 0 或其它：取消退出，仅关闭提示框
    }

    private bool save_project_to(File file) {
        try {
            canvas.save_project(file);
            current_project_file = file;
            mark_clean();
            return true;
        } catch (Error e) {
            set_status(tr("保存工程失败：%s").printf(e.message));
            var err = new Gtk.AlertDialog("%s", tr("保存工程失败"));
            err.detail = e.message;
            err.buttons = { tr("确定") };
            err.cancel_button = 0;
            err.default_button = 0;
            err.show(this);
            return false;
        }
    }

    private void save_current_project() {
        if (current_project_file != null) {
            save_project_to(current_project_file);
        } else {
            save_project_dialog();
        }
    }

    // 退出对话框选了「保存」：已有工程路径直接写回并关闭；否则弹出标准保存对话框
    private void save_then_close() {
        if (current_project_file != null) {
            if (save_project_to(current_project_file)) {
                allow_close = true;
                close();
            }
            return;
        }
        var dialog = new FileChooserNative(tr("保存工程"), this, FileChooserAction.SAVE, tr("保存"), tr("取消"));
        dialog.set_filter(project_filter());
        dialog.set_current_name("mark.vmark");
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null && save_project_to(file)) {
                    dialog.destroy();
                    allow_close = true;
                    close();
                    return;
                }
            }
            dialog.destroy(); // 取消保存或保存失败：留在当前窗口不退出
        });
        dialog.show();
    }

    private void save_project_dialog() {
        var dialog = new FileChooserNative(tr("保存工程"), this, FileChooserAction.SAVE, tr("保存"), tr("取消"));
        dialog.set_filter(project_filter());
        dialog.set_current_name("mark.vmark");
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    save_project_to(file);
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void import_svg_dialog() {
        var dialog = new FileChooserNative(tr("导入 SVG"), this, FileChooserAction.OPEN, tr("导入"), tr("取消"));
        var svg_filter = new FileFilter();
        svg_filter.name = tr("SVG 矢量图");
        svg_filter.add_pattern("*.svg");
        svg_filter.add_mime_type("image/svg+xml");
        dialog.set_filter(svg_filter);
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.import_svg(file);
                    } catch (Error e) {
                        set_status(tr("导入 SVG 失败：%s").printf(e.message));
                        var err = new Gtk.AlertDialog("%s", tr("导入 SVG 失败"));
                        err.detail = e.message;
                        err.buttons = { tr("确定") };
                        err.cancel_button = 0;
                        err.default_button = 0;
                        err.show(this);
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void export_png_dialog() {
        var dialog = new FileChooserNative(tr("导出 PNG"), this, FileChooserAction.SAVE, tr("导出"), tr("取消"));
        var png_filter = new FileFilter();
        png_filter.name = tr("PNG 图片");
        png_filter.add_pattern("*.png");
        dialog.set_filter(png_filter);
        dialog.set_current_name("mark.png");
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.export_png(file);
                    } catch (Error e) {
                        set_status(tr("导出 PNG 失败：%s").printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    public void open_file(File file) {
        var path = file.get_path() ?? "";

        if (path.has_suffix(".vmark")) {
            try {
                canvas.load_project(file);
                current_project_file = file;
                mark_clean();
            } catch (Error e) {
                set_status(tr("打开工程失败：%s").printf(e.message));
            }
            return;
        }

        if (path.has_suffix(".svg")) {
            try {
                canvas.import_svg(file);
            } catch (Error e) {
                set_status(tr("导入 SVG 失败：%s").printf(e.message));
            }
            return;
        }

        try {
            canvas.load_background(file);
            current_project_file = null;
            mark_clean();
            return;
        } catch (Error e) {
            // 不是可识别的图片，再按工程文件尝试
        }

        try {
            canvas.load_project(file);
            current_project_file = file;
            mark_clean();
        } catch (Error e) {
            set_status(tr("无法打开文件：%s").printf(e.message));
        }
    }
}

public class VectorMarkApplication : Gtk.Application {
    public VectorMarkApplication() {
        Object(application_id: "vector.mark", flags: ApplicationFlags.HANDLES_OPEN);
    }

    protected override void activate() {
        var existing = get_active_window();
        if (existing != null) {
            existing.present();
            return;
        }
        var window = new MarkWindow(this);
        window.present();
    }

    protected override void open(File[] files, string hint) {
        var window = get_active_window() as MarkWindow;
        if (window == null) {
            window = new MarkWindow(this);
            window.present();
        }
        if (files.length > 0) {
            window.open_file(files[0]);
        }
    }
}

// GDK 的帧时序断言（gdkframetimings.c:443 / presented 重复调用）由 nouveau + Wayland 的
// presentation feedback 引发，属上游噪音，不影响绘制；只吞掉这两条，其余 GDK 警告照旧打印。
private static void gdk_warning_filter(string? domain, LogLevelFlags levels, string message) {
    if (message.contains("gdk_frame_timings_throttling_hint") ||
        message.contains("gdk_frame_timings_presented")) {
        return;
    }
    stderr.printf("(vector-mark): %s-WARNING **: %s\n", domain ?? "Gdk", message);
}

// 无窗口自测：覆盖马赛克像素效果、工程序列化与撤销/重做核心逻辑。
private static int run_self_tests() {
    Gtk.init();
    var gesture_canvas = new MarkCanvas();
    string gesture_error = gesture_canvas.run_mosaic_gesture_test();
    if (gesture_error != "") {
        stderr.printf("self-test: gesture mosaic failed: %s\n", gesture_error);
        return 1;
    }

    string dir = GLib.Path.build_filename("/tmp", "vector-mark-selftest-%u".printf(Random.next_int()));
    DirUtils.create_with_parents(dir, 0700);

    var bg = new Pixbuf(Colorspace.RGB, false, 8, 40, 40);
    bg.fill(0xffffffffu); // RGBA 白底
    unowned uint8[] raw = bg.get_pixels();
    int stride = bg.get_rowstride();
    int channels = bg.get_n_channels();
    for (int y = 20; y < 40; y++) {
        for (int x = 0; x < 40; x++) {
            int offset = y * stride + x * channels;
            raw[offset] = 0;
            raw[offset + 1] = 0;
            raw[offset + 2] = 0;
            raw[offset + 3] = 255;
        }
    }
    string bg_path = GLib.Path.build_filename(dir, "bg.png");
    try {
        bg.save(bg_path, "png");
        var canvas = new MarkCanvas();
        canvas.load_background(File.new_for_path(bg_path));
        if (canvas.can_undo() || canvas.can_redo()) {
            stderr.printf("self-test: loading background must clear history\n");
            return 1;
        }

        var mosaic = new MarkItem("mosaic");
        mosaic.x = 0;
        mosaic.y = 0;
        mosaic.w = 20;
        mosaic.h = 40;
        mosaic.block_size = 40;
        if (mosaic.shadow) {
            stderr.printf("self-test: mosaic shadow must default off\n");
            return 1;
        }

        canvas.push_undo_snapshot();
        mosaic.selected = true;
        MarkItem[] with_mosaic = canvas.items;
        with_mosaic += mosaic;
        canvas.items = with_mosaic;
        string png_path = GLib.Path.build_filename(dir, "out.png");
        canvas.export_png(File.new_for_path(png_path));
        var rendered = new Pixbuf.from_file(png_path);
        unowned uint8[] out_raw = rendered.get_pixels();
        int out_stride = rendered.get_rowstride();
        int inside = 10 * out_stride + 10 * channels; // 马赛克内：半白半黑混合成灰色
        int outside = 10 * out_stride + 30 * channels; // 马赛克外：仍为白色
        int gray = out_raw[inside];
        if (gray < 80 || gray > 175 || out_raw[outside] < 245) {
            stderr.printf("self-test: unexpected mosaic pixels inside=%d outside=%d\n", gray, out_raw[outside]);
            return 1;
        }

        canvas.push_undo_snapshot();
        mosaic.block_size = 8;
        canvas.undo();
        if (canvas.selected_item() == null || Math.fabs(canvas.selected_item().block_size - 40) > 0.01) {
            stderr.printf("self-test: undo property failed\n");
            return 1;
        }
        canvas.redo();
        if (canvas.items.length != 1 || Math.fabs(canvas.items[0].block_size - 8) > 0.01) {
            stderr.printf("self-test: redo property failed\n");
            return 1;
        }

        string project_path = GLib.Path.build_filename(dir, "test.vmark");
        canvas.save_project(File.new_for_path(project_path));
        var loaded = new MarkCanvas();
        loaded.load_project(File.new_for_path(project_path));
        if (loaded.items.length != 1 || loaded.items[0].type != "mosaic" ||
            Math.fabs(loaded.items[0].block_size - 8) > 0.01 || loaded.items[0].shadow) {
            stderr.printf("self-test: project roundtrip failed\n");
            return 1;
        }

        var loaded_item = loaded.items[0];
        loaded_item.selected = true;
        loaded.delete_selected();
        if (loaded.items.length != 0 || !loaded.can_undo()) {
            stderr.printf("self-test: delete failed\n");
            return 1;
        }
        loaded.undo();
        if (loaded.items.length != 1 || loaded.items[0].selected == false) {
            stderr.printf("self-test: undo delete failed\n");
            return 1;
        }
        loaded.redo();
        if (loaded.items.length != 0) {
            stderr.printf("self-test: redo delete failed\n");
            return 1;
        }

        // SVG：导入、手柄旋转/缩放、撤销隔离、直接删除与工程往返持久化。
        string svg_path = GLib.Path.build_filename(dir, "sample.svg");
        string svg_xml = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\">" +
                         "<rect x=\"0\" y=\"0\" width=\"60\" height=\"80\" fill=\"#ff0000\"/>" +
                         "<circle cx=\"90\" cy=\"40\" r=\"25\" fill=\"#0000ff\"/></svg>";
        FileUtils.set_contents(svg_path, svg_xml);
        var svg_canvas = new MarkCanvas();
        string svg_err = svg_canvas.run_svg_gesture_test(File.new_for_path(svg_path));
        if (svg_err != "") {
            stderr.printf("self-test: SVG gesture/history failed: %s\n", svg_err);
            return 1;
        }

        svg_canvas.import_svg(File.new_for_path(svg_path));
        svg_canvas.items[0].rotation = 37;
        double saved_svg_w = svg_canvas.items[0].w;
        string svg_project_path = GLib.Path.build_filename(dir, "svg.vmark");
        svg_canvas.save_project(File.new_for_path(svg_project_path));
        var svg_loaded = new MarkCanvas();
        svg_loaded.load_project(File.new_for_path(svg_project_path));
        if (svg_loaded.items.length != 1 || svg_loaded.items[0].type != "svg" ||
            Math.fabs(svg_loaded.items[0].rotation - 37) > 0.01 ||
            Math.fabs(svg_loaded.items[0].w - saved_svg_w) > 0.01 ||
            svg_loaded.items[0].svg_data == "" || svg_loaded.can_undo()) {
            stderr.printf("self-test: SVG project roundtrip failed\n");
            return 1;
        }
        FileUtils.remove(svg_path);
        FileUtils.remove(svg_project_path);

        // 超出 SVG 自身可视范围（width/height 视口）的元素，即便 overflow="visible" 也不应画出来。
        string over_path = GLib.Path.build_filename(dir, "overflow.svg");
        string over_xml = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\" overflow=\"visible\">" +
                          "<rect x=\"0\" y=\"0\" width=\"100\" height=\"100\" fill=\"#ff0000\"/>" +
                          "<rect x=\"300\" y=\"0\" width=\"80\" height=\"100\" fill=\"#000000\"/></svg>";
        FileUtils.set_contents(over_path, over_xml);
        var over_canvas = new MarkCanvas();
        over_canvas.background = new Pixbuf(Colorspace.RGB, false, 8, 600, 300);
        over_canvas.background.fill(0xffffffffu);
        over_canvas.background_path = "";
        over_canvas.import_svg(File.new_for_path(over_path));
        var over_item = over_canvas.items[0];
        over_item.x = 50; over_item.y = 50; over_item.w = 100; over_item.h = 100;
        over_item.rotation = 0;
        string over_png = GLib.Path.build_filename(dir, "overflow.png");
        over_canvas.export_png(File.new_for_path(over_png));
        var over_pb = new Pixbuf.from_file(over_png);
        unowned uint8[] opx = over_pb.get_pixels();
        int ostr = over_pb.get_rowstride();
        int och = over_pb.get_n_channels();
        int o_in = 100 * ostr + 80 * och;   // 视口内红色区域
        int o_out = 100 * ostr + 360 * och; // 原 SVG x=300..380 映射后落在视口右侧之外
        if (opx[o_in] < 200 || opx[o_out + 1] < 240 || opx[o_out + 2] < 240) {
            stderr.printf("self-test: off-viewport SVG content must be clipped (in_r=%d out_g=%d)\n", opx[o_in], opx[o_out + 1]);
            return 1;
        }
        FileUtils.remove(over_path);
        FileUtils.remove(over_png);

        // 同时实例化完整窗口（含标题栏撤销/重做按钮、马赛克工具与属性行），检查 UI 构建。
        var app = new VectorMarkApplication();
        app.register();
        var window = new MarkWindow(app);

        // 精简工程格式：分组名统一用 id；仅保留该形状相关且偏离默认值的属性；兼容旧 [item-N] 格式。
        string compact_path = GLib.Path.build_filename(dir, "compact.vmark");
        var compact_canvas = new MarkCanvas();
        compact_canvas.load_background(File.new_for_path(bg_path));
        var cr_item = new MarkItem("rect");
        cr_item.id = "item-101";
        cr_item.x = 10; cr_item.y = 20; cr_item.w = 60; cr_item.h = 40;
        cr_item.corner_radius = 0; // 偏离默认 20，应保留
        var ln_item = new MarkItem("line");
        ln_item.id = "item-205";
        ln_item.x = 999; // 直线不使用 x/w 等面型坐标，不应写入
        ln_item.x1 = 3; ln_item.y1 = 4; ln_item.x2 = 50; ln_item.y2 = 60;
        ln_item.line_width = 9;
        var ms_item = new MarkItem("mosaic");
        ms_item.id = "item-309";
        ms_item.x = 5; ms_item.y = 6; ms_item.w = 30; ms_item.h = 25;
        var num_item = new MarkItem("number");
        num_item.id = "item-410";
        num_item.text = "❸";
        num_item.x = 15; num_item.y = 16;
        num_item.measure_text(compact_canvas);
        compact_canvas.items = { cr_item, ln_item, ms_item, num_item };
        compact_canvas.save_project(File.new_for_path(compact_path));

        var ckf = new KeyFile();
        ckf.load_from_file(compact_path, KeyFileFlags.NONE);
        string[] rkeys = ckf.get_keys("item-101");
        bool r_has_id = false, r_has_x1 = false, r_has_lw = false, r_has_block = false, r_has_font = false;
        foreach (string k in rkeys) {
            if (k == "id") r_has_id = true;
            if (k == "x1" || k == "x2") r_has_x1 = true;
            if (k == "line_width") r_has_lw = true;
            if (k == "block_size" || k == "text" || k == "rotation" || k == "shadow") r_has_block = true;
            if (k == "font" || k == "stroke" || k == "fill") r_has_font = true;
        }
        if (r_has_id || r_has_x1 || r_has_lw || r_has_block || r_has_font ||
            !ckf.has_key("item-101", "corner_radius") || ckf.get_double("item-101", "corner_radius") != 0 ||
            !ckf.has_group("item-205") || ckf.has_group("item-0") ||
            ckf.has_key("item-205", "x") || !ckf.has_key("item-205", "x1") ||
            !ckf.has_key("item-205", "line_width") ||
            ckf.has_key("item-309", "block_size") || ckf.has_key("item-309", "stroke") ||
            ckf.has_key("item-309", "shadow") || !ckf.has_key("item-410", "text")) {
            stderr.printf("self-test: compact vmark keys wrong\n");
            return 1;
        }

        var compact_loaded = new MarkCanvas();
        compact_loaded.load_project(File.new_for_path(compact_path));
        if (compact_loaded.items.length != 4 || compact_loaded.items[0].id != "item-101" ||
            Math.fabs(compact_loaded.items[1].x1 - 3) > 0.01 ||
            Math.fabs(compact_loaded.items[1].line_width - 9) > 0.01 ||
            compact_loaded.items[2].text != "Text" ||
            compact_loaded.items[3].text != "❸" || compact_loaded.items[3].shadow != true) {
            stderr.printf("self-test: compact vmark roundtrip wrong\n");
            return 1;
        }

        // 旧格式：分组 [item-0] 与 id=item-77 不同，读取后再次保存统一成 id 分组。
        string legacy_path = GLib.Path.build_filename(dir, "legacy.vmark");
        FileUtils.set_contents(legacy_path,
            "[background]\npath=" + bg_path + "\n\n" +
            "[item-0]\nid=item-77\ntype=rect\nx=8\ny=9\nw=20\nh=10\nline_width=5\n" +
            "stroke=rgb(229,57,53)\nshadow=true\n");
        var legacy_canvas = new MarkCanvas();
        legacy_canvas.load_project(File.new_for_path(legacy_path));
        if (legacy_canvas.items.length != 1 || legacy_canvas.items[0].id != "item-77") {
            stderr.printf("self-test: legacy vmark id failed\n");
            return 1;
        }
        legacy_canvas.save_project(File.new_for_path(legacy_path));
        var legacy_kf = new KeyFile();
        legacy_kf.load_from_file(legacy_path, KeyFileFlags.NONE);
        if (!legacy_kf.has_group("item-77") || legacy_kf.has_group("item-0") || legacy_kf.has_key("item-77", "id")) {
            stderr.printf("self-test: legacy vmark resave not unified by id\n");
            return 1;
        }

        // 拖放/替换背景：底图换掉、已有图形保留且坐标不动，副标题显示新背景文件名；拖放 SVG 则新增 SVG 图形。
        string bg2_path = GLib.Path.build_filename(dir, "bg2-name.png");
        var bg2 = new Pixbuf(Colorspace.RGB, false, 8, 64, 32);
        bg2.fill(0xffcc00ffu);
        bg2.save(bg2_path, "png");
        int bg_changed_count = 0;
        compact_loaded.background_changed.connect(() => { bg_changed_count++; });
        compact_loaded.replace_background(File.new_for_path(bg2_path));
        if (compact_loaded.items.length != 4 || compact_loaded.items[0].x != 10 ||
            compact_loaded.background_path != bg2_path || compact_loaded.doc_width() != 64 ||
            bg_changed_count != 1) {
            stderr.printf("self-test: replace_background must preserve items and update title signal\n");
            return 1;
        }

        window.open_file(File.new_for_path(bg_path));
        window.add_test_rect();
        string home_dir = Environment.get_home_dir();
        if (MarkWindow.format_background_path(home_dir + "/图片/a.png") != "~/图片/a.png" ||
            MarkWindow.format_background_path(bg2_path) != bg2_path) {
            stderr.printf("self-test: background path ~ formatting failed\n");
            return 1;
        }
        if (!window.handle_dropped_files({ File.new_for_path(bg2_path) }) ||
            window.annotation_count != 1 || window.background_subtitle != bg2_path) {
            stderr.printf("self-test: window image drop failed: count=%d subtitle=%s\n",
                          window.annotation_count, window.background_subtitle);
            return 1;
        }
        string drop_svg_path = GLib.Path.build_filename(dir, "drop.svg");
        FileUtils.set_contents(drop_svg_path,
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"30\"><rect width=\"40\" height=\"30\" fill=\"#00ff00\"/></svg>");
        if (!window.handle_dropped_files({ File.new_for_path(drop_svg_path) }) ||
            window.annotation_count != 2 || window.background_subtitle != bg2_path) {
            stderr.printf("self-test: window SVG drop must import SVG without changing background\n");
            return 1;
        }
        FileUtils.remove(drop_svg_path);
        FileUtils.remove(bg2_path);

        window.close();

        FileUtils.remove(bg_path);
        FileUtils.remove(png_path);
        FileUtils.remove(project_path);
        DirUtils.remove(dir);
        stdout.printf("SELF-TEST PASS: mosaic, SVG import/scale/rotate/delete, project roundtrip, undo/redo\n");
        return 0;
    } catch (Error e) {
        stderr.printf("self-test error: %s\n", e.message);
        return 1;
    }
}

public static int main(string[] args) {
    GLib.Log.set_handler("Gdk", LogLevelFlags.LEVEL_WARNING, gdk_warning_filter);

    for (int i = 1; i < args.length; i++) {
        if (args[i] == "--self-test") return run_self_tests();
    }

    // 先按用户 locale 生效，再绑定翻译域（GTK 初始化时还会再设一次，无副作用）
    GLib.Intl.setlocale(GLib.LocaleCategory.ALL, "");

    // 绑定翻译域：mo 在 <localedir>/<lang>/LC_MESSAGES/vector-mark.mo
    GLib.Intl.bindtextdomain(VmConfig.GETTEXT_PACKAGE, find_localedir());
    GLib.Intl.bind_textdomain_codeset(VmConfig.GETTEXT_PACKAGE, "UTF-8");
    GLib.Intl.textdomain(VmConfig.GETTEXT_PACKAGE);

    var app = new VectorMarkApplication();
    return app.run(args);
}
