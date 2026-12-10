# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
project('dodo-keyboard', 'c',
  version: '0.1.2',
  license: 'GPL-2.0-or-later',
  meson_version: '>= 1.0',
  default_options: ['c_std=gnu11', 'warning_level=2'])

add_project_arguments('-DG_LOG_DOMAIN="dodo-keyboard"', '-Wno-unused-parameter', language: 'c')

glib = dependency('glib-2.0', version: '>= 2.74')
# 1.23: the client's buffer of requests grows instead of failing the display when it is full
wayland_client = dependency('wayland-client', version: '>= 1.23')
scanner = find_program(dependency('wayland-scanner', native: true).get_variable('wayland_scanner'))

# The protocol: a copy of the file the compositor's patch adds (Dodotux's labwc, patch 0008)
protocol = files('protocol/dodo-keyboard-layout-v1.xml')
protocol_code = custom_target('protocol-code',
  input: protocol, output: 'dodo-keyboard-layout-v1-protocol.c',
  command: [scanner, 'private-code', '@INPUT@', '@OUTPUT@'])
protocol_client = custom_target('protocol-client',
  input: protocol, output: 'dodo-keyboard-layout-v1-client-protocol.h',
  command: [scanner, 'client-header', '@INPUT@', '@OUTPUT@'])

# The core: no GTK, shared by the command and every front (the xfce4-panel plugin today)
core = static_library('dodo-keyboard-core',
  'src/core/dk-client.c', 'src/core/dk-label.c', protocol_code, protocol_client,
  dependencies: [glib, wayland_client],
  pic: true)
core_dep = declare_dependency(
  link_with: core,
  include_directories: include_directories('src/core'),
  sources: protocol_client,
  dependencies: [glib, wayland_client])

cli = executable('dodo-keyboard', 'src/cli/main.c',
  dependencies: core_dep,
  install: true)

panel = dependency('libxfce4panel-2.0', required: get_option('xfce4-panel-plugin'))
gtk = dependency('gtk+-3.0', required: get_option('xfce4-panel-plugin'))
if panel.found() and gtk.found()
  shared_module('dodo-keyboard', 'src/xfce4/plugin.c',
    dependencies: [core_dep, panel, gtk, meson.get_compiler('c').find_library('m', required: false)],
    name_prefix: 'lib',
    install: true,
    install_dir: get_option('libdir') / 'xfce4' / 'panel' / 'plugins')
  install_data('src/xfce4/dodo-keyboard.desktop',
    install_dir: get_option('datadir') / 'xfce4' / 'panel' / 'plugins')
endif

if get_option('tests')
  wayland_server = dependency('wayland-server')
  protocol_server = custom_target('protocol-server',
    input: protocol, output: 'dodo-keyboard-layout-v1-server-protocol.h',
    command: [scanner, 'server-header', '@INPUT@', '@OUTPUT@'])
  fake = static_library('fake-server', 'tests/fake-server.c', protocol_server,
    dependencies: [glib, wayland_server])
  test('label', executable('test-label', 'tests/test-label.c', dependencies: core_dep))
  test('client', executable('test-client', 'tests/test-client.c',
    link_with: fake, dependencies: [core_dep, wayland_server]))
  test('cli', executable('test-cli', 'tests/test-cli.c',
    link_with: fake, dependencies: [core_dep, wayland_server]),
    args: [cli.full_path()], depends: cli)
endif
