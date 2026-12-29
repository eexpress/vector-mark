// 通过运行时 dlopen 加载 librsvg-2.so.2，无需编译期 librsvg2-devel 头文件。
// SVG 每次绘制直接以 Cairo 矢量方式渲染，缩放、旋转和导出 PNG 均保持清晰。
#include <cairo.h>
#include <glib.h>
#include <glib-object.h>
#include <dlfcn.h>
#include <math.h>
#include <string.h>

typedef void *(*rsvg_new_from_data_fn)(const unsigned char *, size_t, GError **);
typedef int (*rsvg_intrinsic_size_fn)(void *, double *, double *);
typedef void (*rsvg_dimensions_fn)(void *, void *);
typedef int (*rsvg_render_cairo_fn)(void *, cairo_t *, GError **);
typedef int (*rsvg_render_doc_fn)(void *, cairo_t *, const void *, GError **);

struct rsvg_rect {
    double x;
    double y;
    double width;
    double height;
};

static rsvg_new_from_data_fn fn_new_from_data = NULL;
static rsvg_intrinsic_size_fn fn_intrinsic_size = NULL;
static rsvg_dimensions_fn fn_dimensions = NULL;
static rsvg_render_cairo_fn fn_render_cairo = NULL;
static rsvg_render_doc_fn fn_render_doc = NULL;
static int rsvg_loaded = 0;

struct rsvg_dim_data {
    int width;
    int height;
    int em;
    int ex;
};

static int ensure_rsvg_loaded(char **err_out) {
    if (rsvg_loaded) return fn_new_from_data != NULL;
    rsvg_loaded = 1;
    void *lib = dlopen("librsvg-2.so.2", RTLD_NOW | RTLD_LOCAL);
    if (!lib) lib = dlopen("librsvg-2.so", RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        if (err_out) *err_out = g_strdup("无法加载 librsvg-2.so.2（请安装 librsvg2）");
        return 0;
    }
    fn_new_from_data = (rsvg_new_from_data_fn)dlsym(lib, "rsvg_handle_new_from_data");
    fn_intrinsic_size = (rsvg_intrinsic_size_fn)dlsym(lib, "rsvg_handle_get_intrinsic_size_in_pixels");
    fn_dimensions = (rsvg_dimensions_fn)dlsym(lib, "rsvg_handle_get_dimensions");
    fn_render_cairo = (rsvg_render_cairo_fn)dlsym(lib, "rsvg_handle_render_cairo");
    fn_render_doc = (rsvg_render_doc_fn)dlsym(lib, "rsvg_handle_render_document");
    if (!fn_new_from_data || (!fn_render_doc && !fn_render_cairo)) {
        if (err_out) *err_out = g_strdup("librsvg 缺少必要的渲染接口");
        return 0;
    }
    return 1;
}

static void query_size(void *handle, double *out_w, double *out_h) {
    double w = 0, h = 0;
    int ok = 0;
    if (fn_intrinsic_size) ok = fn_intrinsic_size(handle, &w, &h);
    if (!ok && fn_dimensions) {
        struct rsvg_dim_data dim = {0, 0, 0, 0};
        fn_dimensions(handle, &dim);
        w = dim.width;
        h = dim.height;
    }
    if (w <= 0) w = 100;
    if (h <= 0) h = 100;
    *out_w = w;
    *out_h = h;
}

void *vm_svg_load_base64(const char *b64, double *out_w, double *out_h, char **err_out) {
    if (err_out) *err_out = NULL;
    if (!ensure_rsvg_loaded(err_out)) return NULL;

    gsize len = 0;
    guchar *raw = g_base64_decode(b64 ? b64 : "", &len);
    if (!raw || len == 0) {
        g_free(raw);
        if (err_out) *err_out = g_strdup("SVG 内容为空");
        return NULL;
    }

    GError *gerr = NULL;
    void *handle = fn_new_from_data(raw, len, &gerr);
    g_free(raw);
    if (!handle) {
        if (err_out) *err_out = g_strdup(gerr ? gerr->message : "无效的 SVG 文件");
        if (gerr) g_error_free(gerr);
        return NULL;
    }
    query_size(handle, out_w, out_h);
    return handle;
}

// librsvg 2.63 的 CompositingAffines 直接用 transform_distance(1,1) 估算 scale_x/scale_y，
// 当交给它的 Cairo CTM 带旋转且角度落在 45°/135° 等值时 xx+xy 为 0，compositing 矩阵不可逆，
// Rust unwrap() 会直接 panic 并 abort 整个进程。
// 规避方法：始终在“纯正交缩放、零旋转”的离屏 ImageSurface 上调 librsvg，再按目标 CTM（含旋转）贴回。
// 离屏像素尺寸取当前 CTM 的实际设备缩放，屏幕缩放与导出 PNG 都保持清晰。
int vm_svg_render(cairo_t *cr, void *handle, double natural_w, double natural_h,
                  double target_w, double target_h) {
    if (!cr || !handle || natural_w <= 0 || natural_h <= 0 || target_w <= 0 || target_h <= 0)
        return 0;
    if (!ensure_rsvg_loaded(NULL)) return 0;

    cairo_matrix_t m;
    cairo_get_matrix(cr, &m);
    double dsx = hypot(m.xx, m.yx);
    double dsy = hypot(m.xy, m.yy);
    if (dsx < 0.01) dsx = 1.0;
    if (dsy < 0.01) dsy = 1.0;

    int pw = (int)ceil(target_w * dsx);
    int ph = (int)ceil(target_h * dsy);
    if (pw < 1) pw = 1;
    if (ph < 1) ph = 1;
    if (pw > 8192) pw = 8192;
    if (ph > 8192) ph = 8192;

    cairo_surface_t *surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, pw, ph);
    if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(surf);
        return 0;
    }
    cairo_t *scr = cairo_create(surf);
    cairo_scale(scr, (double)pw / natural_w, (double)ph / natural_h);

    int ok = 0;
    if (fn_render_doc) {
        struct rsvg_rect viewport = {0.0, 0.0, natural_w, natural_h};
        ok = fn_render_doc(handle, scr, &viewport, NULL);
    } else {
        ok = fn_render_cairo(handle, scr, NULL);
    }
    cairo_destroy(scr);
    cairo_surface_flush(surf);

    if (ok) {
        cairo_save(cr);
        cairo_scale(cr, target_w / (double)pw, target_h / (double)ph);
        cairo_set_source_surface(cr, surf, 0, 0);
        cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
        cairo_paint(cr);
        cairo_restore(cr);
    }

    cairo_surface_destroy(surf);
    return ok;
}

void *vm_svg_ref(void *handle) {
    return handle ? g_object_ref(handle) : NULL;
}

void vm_svg_unref(void *handle) {
    if (handle) g_object_unref(handle);
}

void vm_svg_free_string(char *str) {
    g_free(str);
}
