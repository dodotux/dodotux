/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright (C) 2026 The Dodotux authors */
/*
 * A compositor stand-in for the tests: a Wayland server in the test's own process with a wl_seat
 * and, unless told otherwise, dodo_keyboard_layout_manager_v1. It behaves as the compositor does
 * (the state on get_keyboard, a switch told to every client), and a test may also send events of
 * its own, to see what a client does with them.
 */
#ifndef FAKE_SERVER_H
#define FAKE_SERVER_H

#include <glib.h>
#include <stdint.h>

typedef struct FakeServer FakeServer;

/* Needs $XDG_RUNTIME_DIR; layouts are "code:variant:name" */
FakeServer *fake_server_new(gboolean with_manager, const char *const *layouts);
void fake_server_free(FakeServer *server);
const char *fake_server_socket(FakeServer *server);
/* Handles what clients sent and sends them what is queued, waiting at most timeout_ms */
void fake_server_pump(FakeServer *server, int timeout_ms);

/* While locked, set and set_relative are ignored, as the compositor does */
void fake_server_set_locked(FakeServer *server, gboolean locked);
/* A set or set_relative brings a new keymap (same layouts, a new serial) before it is made */
void fake_server_set_renew_on_set(FakeServer *server, gboolean renew);
/* Switches as a key binding would: every client is told */
void fake_server_switch(FakeServer *server, uint32_t index);
/* A new keymap: the serial grows, layout 0, the full state to every client */
void fake_server_new_keymap(FakeServer *server, const char *const *layouts);

/* Raw events to every client, for what the compositor itself never sends */
void fake_server_send_layout(FakeServer *server, uint32_t index, const char *name,
	const char *code, const char *variant);
void fake_server_send_current(FakeServer *server, uint32_t index);
void fake_server_send_previous(FakeServer *server, uint32_t index);
void fake_server_send_locks(FakeServer *server, uint32_t caps, uint32_t num);
void fake_server_send_done(FakeServer *server, uint32_t serial);
/* Ends every client's connection with a protocol error, or closes it */
void fake_server_post_error(FakeServer *server);
void fake_server_disconnect(FakeServer *server);

/* What clients asked for */
guint fake_server_n_set(FakeServer *server);
guint fake_server_n_relative(FakeServer *server);
guint fake_server_n_clients(FakeServer *server);

#endif /* FAKE_SERVER_H */
