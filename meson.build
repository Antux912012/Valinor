project(
  'valinor',
  'c', 'vala',
  version: '0.0.1',
  license: 'GPL-3.0-or-later',
  meson_version: '>= 0.62.0',
  default_options: [
    'c_std=c11',
    'warning_level=2',
    'buildtype=release',
    'b_lto=true',
  ]
)

add_project_arguments(['-D_GNU_SOURCE'], language: 'c')

glib_dep     = dependency('glib-2.0', version: '>= 2.80')
gobject_dep  = dependency('gobject-2.0', version: '>= 2.80')
gio_dep      = dependency('gio-2.0', version: '>= 2.80')
gio_unix_dep = dependency('gio-unix-2.0', version: '>= 2.80')
gtk4_dep     = dependency('gtk4', version: '>= 4.18')
adw_dep      = dependency('libadwaita-1', version: '>= 1.8')

sulimo_sub = subproject(
  'sulimo',
  default_options: [
    'enable_valinor=false',
    'enable_tests=false',
    'enable_vulkan=' + (get_option('enable_vulkan') ? 'true' : 'false'),
  ]
)

sulimo_kernels_vala_dep = sulimo_sub.get_variable('sulimo_kernels_vala_dep')
sulimo_core_dep         = sulimo_sub.get_variable('sulimo_core_dep')

subdir('src')
