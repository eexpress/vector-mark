// Vector Mark: GTK4 + Vala 矢量标注原型（第一阶段）
// 支持：打开图片、矩形/椭圆/直线/箭头/文字、选择移动、删除、属性调整、PNG 导出、工程保存/打开。
using Gtk;
using Cairo;
using Gdk;
using Pango;

public enum Tool {
    SELECT,
    RECT,
    ELLIPSE,
    LINE,
    ARROW,
    TEXT,
}

// Pango 只认可真实字体族，“Sans/Serif/Monospace”这类只是 fontconfig 的虚拟别名，
// 传给字体对话框时会出现“找不到字体”的空白状态，所以统一换成系统里真实存在的字体族。
const int DEFAULT_FONT_SIZE = 32;
const double SHADOW_MAX_OFFSET = 5;
const double SHADOW_MAX_BLUR = 5;
const double SHADOW_ALPHA = 0.62;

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
    public string font_desc;
    public string text;
    public bool selected;
    public bool shadow = false;
    public double shadow_dx = 2;
    public double shadow_dy = 2;
    public double shadow_blur = 2;

    public MarkItem(string type) {
        this.id = "item-%d".printf(next_id++);
        this.type = type;
        this.stroke = {};
        this.stroke.parse("#e53935");
        this.fill = {};
        this.fill.parse("#1e88e533");
        this.line_width = 5;
        this.font_desc = default_font_desc();
        this.text = "Text";

        // 各类标注默认都带投影（方框/椭圆的阴影落在边框上，见 draw_silhouette）
        this.shadow = true;
    }

    public bool is_line_like() {
        return type == "line" || type == "arrow";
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
        if (type != "text") return;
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
        } else if (type == "text") {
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
            cr.rectangle(x, y, w, h);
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
        } else if (type == "text") {
            var layout = owner.create_pango_layout(repair_text(text));
            layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
            cr.move_to(x, y);
            Pango.cairo_show_layout(cr, layout);
        }
    }

    public void draw(Cairo.Context cr, Widget owner) {
        cr.save();
        cr.set_line_width(line_width);
        cr.set_source_rgba(stroke.red, stroke.green, stroke.blue, stroke.alpha);

        if (type == "rect") {
            cr.set_source_rgba(fill.red, fill.green, fill.blue, fill.alpha);
            cr.rectangle(x, y, w, h);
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
        } else if (type == "text") {
            var layout = owner.create_pango_layout(repair_text(text));
            layout.set_font_description(FontDescription.from_string(normalize_font(font_desc)));
            cr.move_to(x, y);
            Pango.cairo_show_layout(cr, layout);
        }

        cr.restore();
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

public class MarkCanvas : DrawingArea {
    public signal void selection_changed();
    public signal void status_changed(string text);
    public signal void edit_text_requested();
    public signal void item_created(MarkItem item);
    public signal void zoom_changed(double value);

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
        MarkItem[] next = {};
        foreach (var item in items) {
            if (item.selected) {
                removed = true;
            } else {
                next += item;
            }
        }
        if (!removed) return;
        items = next;
        selection_changed.emit();
        queue_draw();
        status_changed.emit("已删除选中对象");
    }

    public void cancel_draft() {
        if (draft == null) return;
        draft = null;
        queue_draw();
    }

    public void load_background(File file) throws Error {
        var path = file.get_path();
        background = new Pixbuf.from_file(path);
        background_path = path;
        items = {};
        draft = null;
        reset_view();
        selection_changed.emit();
        queue_draw();
        status_changed.emit("已打开图片：%s".printf(path));
    }

    public void export_png(File file) throws Error {
        var surface = new ImageSurface(Format.ARGB32, doc_width(), doc_height());
        var cr = new Cairo.Context(surface);
        render_document(cr);
        surface.write_to_png(file.get_path());
        status_changed.emit("PNG 已导出：%s".printf(file.get_path()));
    }

    public void save_project(File file) throws Error {
        var kf = new KeyFile();
        kf.set_string("project", "version", "1");
        kf.set_string("background", "path", background_path);
        kf.set_integer("background", "width", doc_width());
        kf.set_integer("background", "height", doc_height());

        for (int i = 0; i < items.length; i++) {
            var item = items[i];
            var section = "item-%d".printf(i);
            kf.set_string(section, "id", item.id);
            kf.set_string(section, "type", item.type);
            kf.set_double(section, "x", item.x);
            kf.set_double(section, "y", item.y);
            kf.set_double(section, "w", item.w);
            kf.set_double(section, "h", item.h);
            kf.set_double(section, "x1", item.x1);
            kf.set_double(section, "y1", item.y1);
            kf.set_double(section, "x2", item.x2);
            kf.set_double(section, "y2", item.y2);
            kf.set_string(section, "stroke", item.stroke.to_string());
            kf.set_string(section, "fill", item.fill.to_string());
            kf.set_double(section, "line_width", item.line_width);
            kf.set_boolean(section, "shadow", item.shadow);
            kf.set_double(section, "shadow_dx", item.shadow_dx);
            kf.set_double(section, "shadow_dy", item.shadow_dy);
            kf.set_double(section, "shadow_blur", item.shadow_blur);
            kf.set_string(section, "font", item.font_desc);
            kf.set_string(section, "text", item.text);
        }

        kf.save_to_file(file.get_path());
        status_changed.emit("工程已保存：%s".printf(file.get_path()));
    }

    public void load_project(File file) throws Error {
        var kf = new KeyFile();
        kf.load_from_file(file.get_path(), KeyFileFlags.NONE);

        var path = kf.get_string("background", "path");
        if (path != null && path.length > 0 && File.new_for_path(path).query_exists()) {
            background = new Pixbuf.from_file(path);
            background_path = path;
        } else {
            background = null;
            background_path = "";
        }

        reset_view();

        MarkItem[] loaded = {};
        for (int i = 0; ; i++) {
            var section = "item-%d".printf(i);
            if (!kf.has_group(section)) break;

            var type = kf.get_string(section, "type");
            var item = new MarkItem(type);
            item.id = kf.get_string(section, "id");
            if (item.id != null && item.id.has_prefix("item-")) {
                int n = int.parse(item.id.substring(5));
                if (n >= MarkItem.next_id) MarkItem.next_id = n + 1;
            }
            item.x = kf.get_double(section, "x");
            item.y = kf.get_double(section, "y");
            item.w = kf.get_double(section, "w");
            item.h = kf.get_double(section, "h");
            item.x1 = kf.get_double(section, "x1");
            item.y1 = kf.get_double(section, "y1");
            item.x2 = kf.get_double(section, "x2");
            item.y2 = kf.get_double(section, "y2");
            item.stroke.parse(kf.get_string(section, "stroke"));
            item.fill.parse(kf.get_string(section, "fill"));
            item.line_width = kf.get_double(section, "line_width");
            if (kf.has_key(section, "shadow")) item.shadow = kf.get_boolean(section, "shadow");
            if (kf.has_key(section, "shadow_dx")) item.shadow_dx = kf.get_double(section, "shadow_dx");
            if (kf.has_key(section, "shadow_dy")) item.shadow_dy = kf.get_double(section, "shadow_dy");
            if (kf.has_key(section, "shadow_blur")) item.shadow_blur = kf.get_double(section, "shadow_blur");
            item.font_desc = normalize_font(kf.get_string(section, "font"));
            item.text = repair_text(kf.get_string(section, "text"));
            loaded += item;
        }

        items = loaded;
        draft = null;
        queue_draw();
        selection_changed.emit();
        status_changed.emit("工程已打开：%s".printf(file.get_path()));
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

        foreach (var item in items) {
            item.draw_shadow(cr, this);
            item.draw(cr, this);
        }
        if (draft != null) {
            draft.draw_shadow(cr, this);
            draft.draw(cr, this);
        }
    }

    private void draw_selection_overlay(Cairo.Context cr) {
        cr.save();
        double[] dash = { 4, 4 };
        cr.set_dash(dash, 0);
        cr.set_line_width(1.3);
        cr.set_source_rgba(0.1, 0.1, 0.1, 0.8);

        foreach (var item in items) {
            if (!item.selected) continue;
            var b = item.bounds();
            cr.rectangle(b[0] * zoom + pan_x - 4, b[1] * zoom + pan_y - 4,
                         b[2] * zoom + 8, b[3] * zoom + 8);
            cr.stroke();
        }
        cr.restore();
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
            var hit = hit_item(dx, dy);
            clear_selection();
            if (hit != null) {
                hit.selected = true;
                dragging = true;
                selection_changed.emit();
                if (n_press == 2 && hit.type == "text") {
                    edit_text_requested.emit();
                }
            } else {
                // 空白处按住拖动 = 平移视图（画面跟随指针）
                panning = true;
                pan_press_x = x;
                pan_press_y = y;
                set_cursor_from_name("grabbing");
            }
            queue_draw();
            return;
        }

        if (tool == Tool.TEXT) {
            if (n_press > 1) return;

            var item = new MarkItem("text");
            item.x = dx;
            item.y = dy;
            item.measure_text(this);
            MarkItem[] next_items = items;
            next_items += item;
            items = next_items;
            item_created.emit(item);
            clear_selection();
            item.selected = true;
            selection_changed.emit();
            edit_text_requested.emit();
            queue_draw();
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

        if (dragging) {
            var hit = selected_item();
            if (hit != null) {
                hit.move(dx - last_x, dy - last_y);
                last_x = dx;
                last_y = dy;
                queue_draw();
            }
            return;
        }

        if (draft != null) {
            draft.set_bounds_from_press(press_x, press_y, dx, dy);
            queue_draw();
        }
    }

    private void on_released(GestureClick click, int n_press, double x, double y) {
        dragging = false;
        if (panning) {
            panning = false;
            set_cursor_from_name(null);
            return;
        }
        if (draft == null) return;

        var b = draft.bounds();
        bool valid = b[2] >= 3 || b[3] >= 3;
        if (valid) {
            MarkItem[] next_items = items;
            next_items += draft;
            items = next_items;
            clear_selection();
            draft.selected = true;
            selection_changed.emit();
        }
        draft = null;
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
    // 当前使用的描边/填充色：新图形继承这两个值，切换工具不会回到初始红
    private Gdk.RGBA current_stroke = { 0, 0, 0, 1 };
    private Gdk.RGBA current_fill = { 0, 0, 0, 0 };
    private ColorButton stroke_button;
    private SpinButton width_spin;
    private Label fill_label;
    private CheckButton shadow_check;
    private SpinButton shadow_dx_spin;
    private SpinButton shadow_dy_spin;
    private SpinButton shadow_blur_spin;
    private Button font_button;
    private Label font_label;
    private FontDialog font_dialog;
    private TextView text_view;
    private ScrolledWindow text_scroll;
    private Label status_label;
    private Label zoom_label;
    private ToggleButton[] tool_buttons = {};
    private Tool[] tool_values = {};
    private bool syncing_tools = false;
    private bool syncing_text = false;
    private bool text_focus_pending = false;
    private bool syncing_props = false;

    public MarkWindow(Gtk.Application app) {
        Object(application: app);
        title = "Vector Mark";
        set_default_size(1080, 720);

        current_stroke.parse("#e53935");
        current_fill.parse("#1e88e533");

        canvas = new MarkCanvas();
        canvas.selection_changed.connect(sync_properties);
        // 新建的图形直接继承当前颜色，而不是各类型构造里写死的红色
        canvas.item_created.connect((item) => {
            item.stroke = current_stroke;
            item.fill = current_fill;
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
        root.append(build_status());
        set_child(root);
        set_titlebar(build_header());

        var key_controller = new Gtk.EventControllerKey();
        key_controller.key_pressed.connect(on_key_pressed);
        Widget widget = this;
        widget.add_controller(key_controller);

        sync_tool_buttons(Tool.SELECT);
        sync_properties();
    }

    private Widget build_header() {
        var header = new HeaderBar();

        var open_image = new Button.from_icon_name("image-x-generic-symbolic");
        open_image.set_tooltip_text("打开图片");
        open_image.clicked.connect(open_image_dialog);
        header.pack_start(open_image);

        var open_project = new Button.from_icon_name("document-open-symbolic");
        open_project.set_tooltip_text("打开工程");
        open_project.clicked.connect(open_project_dialog);
        header.pack_start(open_project);

        var save_project = new Button.from_icon_name("document-save-symbolic");
        save_project.set_tooltip_text("保存工程");
        save_project.clicked.connect(save_project_dialog);
        header.pack_start(save_project);

        var export_png = new Button.from_icon_name("document-save-as-symbolic");
        export_png.set_tooltip_text("导出 PNG");
        export_png.clicked.connect(export_png_dialog);
        header.pack_end(export_png);

        return header;
    }

    private Widget build_body() {
        var body = new Box(Orientation.HORIZONTAL, 8);

        tool_box = new Box(Orientation.VERTICAL, 6);
        tool_box.margin_start = 8;
        tool_box.margin_top = 8;
        tool_box.margin_bottom = 8;
        body.append(tool_box);

        add_tool_button(Tool.SELECT, "选择");
        add_tool_button(Tool.RECT, "矩形");
        add_tool_button(Tool.ELLIPSE, "椭圆");
        add_tool_button(Tool.LINE, "直线");
        add_tool_button(Tool.ARROW, "箭头");
        add_tool_button(Tool.TEXT, "文字");

        tool_box.append(new Separator(Orientation.HORIZONTAL));
        build_zoom_box(tool_box);

        // 画布直接铺满可视区，缩放/平移由 MarkCanvas 自己用 zoom + pan 处理，
        // 不再依赖 ScrolledWindow（子控件小于视口时会被拉伸，尺寸与滚动条都不可靠）。
        body.append(canvas);

        body.append(build_properties());
        return body;
    }

    private Widget build_properties() {
        var props = new Box(Orientation.VERTICAL, 8);
        props.margin_end = 8;
        props.margin_top = 8;
        props.margin_bottom = 8;
        props.width_request = 176;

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
        alpha_row.append(new Label("不透明度"));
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
        fill_button.set_tooltip_text("填充色（可调不透明度）");
        fill_button.clicked.connect(() => open_fill_popover());

        fill_popover.set_parent(fill_button);
        fill_alpha_scale.value_changed.connect(() => on_fill_alpha(fill_alpha_scale.get_value()));
        fill_alpha_spin.value_changed.connect(() => on_fill_alpha(fill_alpha_spin.value));

        fill_label = new Label("填充色");
        props.append(fill_label);
        props.append(fill_button);

        stroke_button = new ColorButton();
        stroke_button.use_alpha = true;
        stroke_button.color_set.connect(() => apply_stroke());
        props.append(new Label("描边色"));
        props.append(stroke_button);

        width_spin = new SpinButton.with_range(1, 30, 1);
        width_spin.value = 5;
        width_spin.value_changed.connect(() => apply_width());
        props.append(new Label("线宽"));
        props.append(width_spin);

        shadow_check = new CheckButton.with_label("阴影");
        shadow_check.toggled.connect(() => apply_shadow());
        props.append(shadow_check);

        shadow_dx_spin = new SpinButton.with_range(-SHADOW_MAX_OFFSET, SHADOW_MAX_OFFSET, 1);
        shadow_dx_spin.value = 2;
        shadow_dx_spin.value_changed.connect(() => apply_shadow());
        shadow_dy_spin = new SpinButton.with_range(-SHADOW_MAX_OFFSET, SHADOW_MAX_OFFSET, 1);
        shadow_dy_spin.value = 2;
        shadow_dy_spin.value_changed.connect(() => apply_shadow());

        // GTK4 的 SpinButton 最小宽度由主题锁定（实测 112px），两个并排会把面板撑到 254px，
        // 所以 X/Y 改成竖排两行，面板宽度交给 width_request 决定。
        props.append(new Label("阴影偏移 X"));
        props.append(shadow_dx_spin);
        props.append(new Label("阴影偏移 Y"));
        props.append(shadow_dy_spin);

        shadow_blur_spin = new SpinButton.with_range(0, SHADOW_MAX_BLUR, 1);
        shadow_blur_spin.value = 2;
        shadow_blur_spin.value_changed.connect(() => apply_shadow());
        props.append(new Label("阴影模糊"));
        props.append(shadow_blur_spin);

        // 不再用 Gtk.FontButton：4.24 里它包着 FontDialogButton，打开的选择器里字体列表是空的
        // （实测 ListView model=0）。改成普通按钮 + Gtk.FontDialog.choose_font()，走系统选择器，
        // 列表能正常列出 250+ 个字体族。
        font_dialog = new FontDialog();
        font_label = new Label("选择字体");
        font_label.ellipsize = EllipsizeMode.END;
        font_label.width_chars = 8;
        font_label.xalign = 0;

        font_button = new Button();
        font_button.set_child(font_label);
        font_button.clicked.connect(() => pick_font());
        props.append(new Label("字体"));
        props.append(font_button);

        // 多行输入：Entry 不允许换行，改用 TextView + ScrolledWindow，
        // 高度固定加高，内容多时自己滚动；换行符直接进 item.text，绘制由 Pango 处理多行。
        text_view = new TextView();
        text_view.set_wrap_mode(Gtk.WrapMode.NONE);
        text_view.buffer.changed.connect(() => apply_text());
        text_scroll = new ScrolledWindow();
        text_scroll.set_child(text_view);
        text_scroll.set_policy(PolicyType.AUTOMATIC, PolicyType.AUTOMATIC);
        text_scroll.has_frame = true;
        text_scroll.height_request = 132;
        props.append(new Label("文字内容"));
        props.append(text_scroll);

        return props;
    }

    private Widget build_status() {
        status_label = new Label("准备就绪");
        status_label.xalign = 0;
        status_label.margin_start = 8;
        status_label.margin_end = 8;
        status_label.margin_top = 8;
        status_label.margin_bottom = 8;
        return status_label;
    }

    private bool on_key_pressed(uint keyval, uint keycode, ModifierType state) {
        var focus = get_focus();
        if (focus is Editable) return false;

        if ((state & ModifierType.CONTROL_MASK) != 0) {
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
                canvas.cancel_draft();
                canvas.clear_selection();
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
            canvas.clear_selection();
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
            }
        });
        return area;
    }

    private void build_zoom_box(Box box) {
        var zoom_in = new Button.from_icon_name("zoom-in-symbolic");
        zoom_in.set_tooltip_text("放大（滚轮上滚）");
        zoom_in.clicked.connect(() => canvas.zoom_by(1.25));
        box.append(zoom_in);

        zoom_label = new Label("100%");
        zoom_label.add_css_class("dim-label");
        zoom_label.set_tooltip_text("滚轮缩放，中键拖动平移");
        box.append(zoom_label);

        var zoom_out = new Button.from_icon_name("zoom-out-symbolic");
        zoom_out.set_tooltip_text("缩小（滚轮下滚）");
        zoom_out.clicked.connect(() => canvas.zoom_by(1.0 / 1.25));
        box.append(zoom_out);

        var zoom_fit = new Button.from_icon_name("zoom-fit-best-symbolic");
        zoom_fit.set_tooltip_text("适应窗口");
        zoom_fit.clicked.connect(() => canvas.zoom_fit());
        box.append(zoom_fit);

        var zoom_reset = new Button.from_icon_name("zoom-original-symbolic");
        zoom_reset.set_tooltip_text("恢复 100%");
        zoom_reset.clicked.connect(() => canvas.zoom_reset());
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

    private void set_status(string msg) {
        status_label.set_label(repair_text(msg));
    }

    private void sync_properties() {
        var item = canvas.selected_item();
        bool has_item = item != null;
        bool is_text = item != null && item.type == "text";

        // 填充只对面型（方框/椭圆）有意义；直线、箭头、文字是纯描边/纯文字，禁用填充色
        bool can_fill = item != null && (item.type == "rect" || item.type == "ellipse");
        fill_button.sensitive = can_fill;
        fill_label.sensitive = can_fill;
        stroke_button.sensitive = has_item;
        width_spin.sensitive = has_item;
        shadow_check.sensitive = has_item;
        font_button.sensitive = is_text;
        text_scroll.sensitive = is_text;

        if (item == null) {
            shadow_dx_spin.sensitive = false;
            shadow_dy_spin.sensitive = false;
            shadow_blur_spin.sensitive = false;
            update_font_label();
            return;
        }
        syncing_props = true;
        current_fill = item.fill;
        fill_swatch.queue_draw();
        if (fill_popover.get_visible()) set_fill_widgets(item.fill);
        stroke_button.rgba = item.stroke;
        current_stroke = item.stroke;
        width_spin.value = item.line_width;
        shadow_check.active = item.shadow;
        shadow_dx_spin.value = item.shadow_dx;
        shadow_dy_spin.value = item.shadow_dy;
        shadow_blur_spin.value = item.shadow_blur;
        shadow_dx_spin.sensitive = item.shadow;
        shadow_dy_spin.sensitive = item.shadow;
        shadow_blur_spin.sensitive = item.shadow;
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
        item.shadow = shadow_check.active;
        item.shadow_dx = shadow_dx_spin.value;
        item.shadow_dy = shadow_dy_spin.value;
        item.shadow_blur = shadow_blur_spin.value;
        shadow_dx_spin.sensitive = item.shadow;
        shadow_dy_spin.sensitive = item.shadow;
        shadow_blur_spin.sensitive = item.shadow;
        canvas.queue_draw();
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
            item.fill = rgba;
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
        var item = canvas.selected_item();
        if (item == null) return;
        item.stroke = stroke_button.rgba;
        current_stroke = item.stroke;
        canvas.queue_draw();
    }

    private void apply_width() {
        var item = canvas.selected_item();
        if (item == null) return;
        item.line_width = width_spin.value;
        canvas.queue_draw();
    }

    private void update_font_label() {
        var item = canvas.selected_item();
        if (item == null || item.type != "text") {
            font_label.set_text("选择字体");
            return;
        }
        font_label.set_text(normalize_font(item.font_desc));
    }

    private void pick_font() {
        var item = canvas.selected_item();
        if (item == null || item.type != "text") return;
        var target_id = item.id;
        var parent = get_root() as Window;
        var initial = FontDescription.from_string(normalize_font(item.font_desc));

        font_dialog.choose_font.begin(parent, initial, null, (obj, res) => {
            try {
                var desc = font_dialog.choose_font.end(res);
                if (desc == null) return;
                var target = canvas.selected_item();
                if (target == null || target.id != target_id) return;
                target.font_desc = normalize_font(desc.to_string());
                target.measure_text(canvas);
                update_font_label();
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
        canvas.queue_draw();
    }

    private FileFilter image_filter() {
        var filter = new FileFilter();
        filter.name = "图片";
        filter.add_pixbuf_formats();
        return filter;
    }

    private FileFilter project_filter() {
        var filter = new FileFilter();
        filter.name = "Vector Mark 工程";
        filter.add_pattern("*.vmark");
        return filter;
    }

    private void open_image_dialog() {
        var dialog = new FileChooserNative("打开图片", this, FileChooserAction.OPEN, "打开", "取消");
        dialog.set_filter(image_filter());
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.load_background(file);
                    } catch (Error e) {
                        set_status("打开图片失败：%s".printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void open_project_dialog() {
        var dialog = new FileChooserNative("打开工程", this, FileChooserAction.OPEN, "打开", "取消");
        dialog.set_filter(project_filter());
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.load_project(file);
                    } catch (Error e) {
                        set_status("打开工程失败：%s".printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void save_project_dialog() {
        var dialog = new FileChooserNative("保存工程", this, FileChooserAction.SAVE, "保存", "取消");
        dialog.set_filter(project_filter());
        dialog.set_current_name("mark.vmark");
        dialog.response.connect((response_id) => {
            if (response_id == ResponseType.ACCEPT || response_id == ResponseType.OK) {
                var file = dialog.get_file();
                if (file != null) {
                    try {
                        canvas.save_project(file);
                    } catch (Error e) {
                        set_status("保存工程失败：%s".printf(e.message));
                    }
                }
            }
            dialog.destroy();
        });
        dialog.show();
    }

    private void export_png_dialog() {
        var dialog = new FileChooserNative("导出 PNG", this, FileChooserAction.SAVE, "导出", "取消");
        var png_filter = new FileFilter();
        png_filter.name = "PNG 图片";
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
                        set_status("导出 PNG 失败：%s".printf(e.message));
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
            } catch (Error e) {
                set_status("打开工程失败：%s".printf(e.message));
            }
            return;
        }

        try {
            canvas.load_background(file);
            return;
        } catch (Error e) {
            // 不是可识别的图片，再按工程文件尝试
        }

        try {
            canvas.load_project(file);
        } catch (Error e) {
            set_status("无法打开文件：%s".printf(e.message));
        }
    }
}

public class VectorMarkApplication : Gtk.Application {
    public VectorMarkApplication() {
        Object(application_id: "local.vector-mark", flags: ApplicationFlags.HANDLES_OPEN);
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

public static int main(string[] args) {
    GLib.Log.set_handler("Gdk", LogLevelFlags.LEVEL_WARNING, gdk_warning_filter);

    var app = new VectorMarkApplication();
    return app.run(args);
}
