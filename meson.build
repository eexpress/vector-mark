project('vector-mark', ['vala', 'c'],
  version: '0.2.0',
  meson_version: '>= 1.0',
  default_options: ['warning_level=2', 'buildtype=debugoptimized']
)

gtk_dep = dependency('gtk4')
cairo_dep = dependency('cairo')
pixbuf_dep = dependency('gdk-pixbuf-2.0')
pango_dep = dependency('pango')
pangocairo_dep = dependency('pangocairo')
c_compiler = meson.get_compiler('c')
m_dep = c_compiler.find_library('m')

executable('vector-mark',
  'vector-mark.vala',
  dependencies: [gtk_dep, cairo_dep, pixbuf_dep, pango_dep, pangocairo_dep, m_dep],
  install: true
)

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
