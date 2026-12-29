project('vector-mark', ['vala', 'c'],
  version: '0.4.0',
  meson_version: '>= 1.0',
  default_options: ['warning_level=2', 'buildtype=debugoptimized']
)

i18n = import('i18n')
fs = import('fs')

gtk_dep = dependency('gtk4')
cairo_dep = dependency('cairo')
pixbuf_dep = dependency('gdk-pixbuf-2.0')
pango_dep = dependency('pango')
pangocairo_dep = dependency('pangocairo')
glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
c_compiler = meson.get_compiler('c')
m_dep = c_compiler.find_library('m')
dl_dep = c_compiler.find_library('dl', required: false)

# gettext：翻译域固定为项目名；localedir 跟随安装前缀（RPM 构建时就是 /usr/share/locale）。
# 两个值写进生成的 config.vala，程序运行时据此绑定域，保证翻译能被找到。
translation_domain = meson.project_name()
localedir = get_option('localedir')
if not fs.is_absolute(localedir)
  localedir = get_option('prefix') / localedir
endif

config = configuration_data()
config.set_quoted('GETTEXT_PACKAGE', translation_domain)
config.set_quoted('LOCALEDIR', localedir)
config_vala = configure_file(
  input: 'config.vala.in',
  output: 'config.vala',
  configuration: config
)

vm_exe = executable('vector-mark',
  'vector-mark.vala',
  'rsvg_loader.c',
  config_vala,
  dependencies: [gtk_dep, cairo_dep, pixbuf_dep, pango_dep, pangocairo_dep, glib_dep, gobject_dep, m_dep, dl_dep],
  # glib 的 gi18n-lib.h 要求 C 层先定义 GETTEXT_PACKAGE（Vala 的 dgettext 会包含它）
  c_args: ['-DGETTEXT_PACKAGE="' + translation_domain + '"'],
  install: true
)

test('core-self-test', vm_exe, args: ['--self-test'])

subdir('po')

install_data(
  'vector-mark.desktop',
  install_dir: get_option('datadir') / 'applications'
)

install_data(
  'vector-mark.svg',
  install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps'
)

install_data(
  'vector-mark.metainfo.xml',
  install_dir: get_option('datadir') / 'metainfo'
)

install_data(
  'vector-mark-mime.xml',
  install_dir: get_option('datadir') / 'mime' / 'packages'
)
