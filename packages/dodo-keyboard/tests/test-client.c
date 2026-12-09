// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
/* The core against the fake compositor, both in this process: pump() plays the two sides in turn */
#include <unistd.h>
#include "dk-client.h"
#include "dk-client-private.h"
#include "fake-server.h"

static const char *const three[] = { "us::English (US)", "ru::Russian", "ua::Ukrainian", NULL };

typedef struct {
	FakeServer *server;
	DkClient *client;
	guint changes;
} Fixture;

static void
count_changes(DkClient *client, gpointer data)
{
	((Fixture *)data)->changes++;
}

static void
pump(Fixture *f)
{
	for (int i = 0; i < 20; i++) {
		fake_server_pump(f->server, 0);
		if (f->client) {
			dk_client_iterate(f->client, 1);
		}
	}
}

static void
setup_with(Fixture *f, gboolean with_manager)
{
	f->server = fake_server_new(with_manager, three);
	f->client = dk_client_new(fake_server_socket(f->server), NULL);
	g_assert_nonnull(f->client);
	f->changes = 0;
	dk_client_set_changed(f->client, count_changes, f);
	pump(f);
}

static void
setup(Fixture *f, gconstpointer data)
{
	setup_with(f, TRUE);
}

static void
teardown(Fixture *f, gconstpointer data)
{
	dk_client_free(f->client);
	fake_server_free(f->server);
}

/* K1: the state of the first done */
static void
test_state(Fixture *f, gconstpointer data)
{
	g_assert_cmpint(dk_client_status(f->client), ==, DK_STATUS_READY);
	const DkState *s = dk_client_state(f->client);
	g_assert_cmpuint(s->n_layouts, ==, 3);
	g_assert_cmpstr(s->layouts[1].code, ==, "ru");
	g_assert_cmpstr(s->layouts[1].name, ==, "Russian");
	g_assert_cmpuint(s->serial, ==, 0);
	g_assert_cmpuint(s->current, ==, 0);
	g_assert_cmpuint(s->previous, ==, 0);
	g_assert_false(s->caps);
}

/* K4: a change is applied on its done, the list stays */
static void
test_delta(Fixture *f, gconstpointer data)
{
	fake_server_switch(f->server, 2);
	pump(f);
	const DkState *s = dk_client_state(f->client);
	g_assert_cmpuint(s->n_layouts, ==, 3);
	g_assert_cmpuint(s->current, ==, 2);
	g_assert_cmpuint(s->previous, ==, 0);
}

/* K2: events without done change nothing a caller sees */
static void
test_pending(Fixture *f, gconstpointer data)
{
	guint before = f->changes;
	fake_server_send_current(f->server, 2);
	fake_server_send_locks(f->server, 1, 0);
	pump(f);
	g_assert_cmpuint(f->changes, ==, before);
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 0);
	g_assert_false(dk_client_state(f->client)->caps);
	fake_server_send_done(f->server, 0);
	pump(f);
	g_assert_cmpuint(f->changes, ==, before + 1);
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 2);
	g_assert_true(dk_client_state(f->client)->caps);
}

/* K3: a full state replaces the list, never adds to it */
static void
test_new_keymap(Fixture *f, gconstpointer data)
{
	const char *const two[] = { "de:neo:German (Neo 2)", "fr::French", NULL };
	fake_server_new_keymap(f->server, two);
	pump(f);
	const DkState *s = dk_client_state(f->client);
	g_assert_cmpuint(s->n_layouts, ==, 2);
	g_assert_cmpuint(s->serial, ==, 1);
	g_assert_cmpstr(s->layouts[0].variant, ==, "neo");
	g_assert_cmpstr(s->layouts[1].code, ==, "fr");
}

/* A layout out of order is a compositor's bug: left out */
static void
test_layout_out_of_order(Fixture *f, gconstpointer data)
{
	g_test_expect_message("dodo-keyboard", G_LOG_LEVEL_WARNING, "*out of order*");
	fake_server_send_layout(f->server, 0, "English (US)", "us", "");
	fake_server_send_layout(f->server, 2, "Ukrainian", "ua", "");
	fake_server_send_current(f->server, 0);
	fake_server_send_previous(f->server, 0);
	fake_server_send_done(f->server, 0);
	pump(f);
	g_test_assert_expected_messages();
	g_assert_cmpuint(dk_client_state(f->client)->n_layouts, ==, 1);
}

/* A state whose indices name no layout is a compositor's bug: the last good one stays */
static void
test_bad_index_left_out(Fixture *f, gconstpointer data)
{
	g_test_expect_message("dodo-keyboard", G_LOG_LEVEL_WARNING, "*left out*");
	fake_server_send_current(f->server, 7);
	fake_server_send_done(f->server, 0);
	pump(f);
	g_test_assert_expected_messages();
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 0);
	g_test_expect_message("dodo-keyboard", G_LOG_LEVEL_WARNING, "*left out*");
	fake_server_send_current(f->server, 1);
	fake_server_send_previous(f->server, 9);
	fake_server_send_done(f->server, 0);
	pump(f);
	g_test_assert_expected_messages();
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 0);
}

/* K7: a request the compositor would end the connection for is never sent */
static void
test_set_checked(Fixture *f, gconstpointer data)
{
	g_assert_false(dk_client_set(f->client, 0, 3));
	g_assert_false(dk_client_set(f->client, 1, 1));
	pump(f);
	g_assert_cmpuint(fake_server_n_set(f->server), ==, 0);
	g_assert_true(dk_client_set(f->client, 0, 1));
	pump(f);
	g_assert_cmpuint(fake_server_n_set(f->server), ==, 1);
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 1);
	g_assert_true(dk_client_relative(f->client, DK_HOW_LAST));
	pump(f);
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 0);
}

/* K5: no manager, no state ever */
static void
test_no_protocol(void)
{
	Fixture f = { 0 };
	setup_with(&f, FALSE);
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_NO_PROTOCOL);
	g_assert_null(dk_client_state(f.client));
	g_assert_false(dk_client_relative(f.client, DK_HOW_NEXT));
	GError *error = NULL;
	g_assert_false(dk_client_wait_ready(f.client, 100, &error));
	g_assert_error(error, DK_ERROR, DK_ERROR_NO_PROTOCOL);
	g_error_free(error);
	teardown(&f, NULL);
}

/* No compositor at all */
static void
test_no_display(void)
{
	GError *error = NULL;
	g_assert_null(dk_client_new("no-such-wayland-display", &error));
	g_assert_error(error, DK_ERROR, DK_ERROR_NO_DISPLAY);
	g_error_free(error);
}

/* K6: a closed connection and a protocol error: the client is gone, nothing crashes */
static void
test_disconnect(Fixture *f, gconstpointer data)
{
	fake_server_disconnect(f->server);
	pump(f);
	g_assert_cmpint(dk_client_status(f->client), ==, DK_STATUS_GONE);
	g_assert_null(dk_client_state(f->client));
	g_assert_false(dk_client_iterate(f->client, 0));
	g_assert_false(dk_client_set(f->client, 0, 1));
}

static void
test_protocol_error(Fixture *f, gconstpointer data)
{
	fake_server_post_error(f->server);
	pump(f);
	g_assert_cmpint(dk_client_status(f->client), ==, DK_STATUS_GONE);
	GError *error = NULL;
	g_assert_false(dk_client_sync(f->client, 100, &error));
	g_assert_error(error, DK_ERROR, DK_ERROR_GONE);
	g_error_free(error);
}

/* The GLib source: the state arrives through a main loop, and a broken connection ends it */
static void
test_main_loop(void)
{
	Fixture f = { 0 };
	f.server = fake_server_new(TRUE, three);
	f.client = dk_client_new(fake_server_socket(f.server), NULL);
	dk_client_set_changed(f.client, count_changes, &f);
	GMainContext *context = g_main_context_new();
	dk_client_attach(f.client, context);
	for (int i = 0; i < 50 && dk_client_status(f.client) != DK_STATUS_READY; i++) {
		fake_server_pump(f.server, 1);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_READY);
	g_assert_true(dk_client_set(f.client, 0, 2));
	for (int i = 0; i < 50 && dk_client_state(f.client)->current != 2; i++) {
		g_main_context_iteration(context, FALSE);
		fake_server_pump(f.server, 1);
	}
	g_assert_cmpuint(dk_client_state(f.client)->current, ==, 2);
	fake_server_disconnect(f.server);
	for (int i = 0; i < 50 && dk_client_status(f.client) != DK_STATUS_GONE; i++) {
		fake_server_pump(f.server, 1);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_GONE);
	dk_client_free(f.client);
	f.client = NULL;
	g_main_context_unref(context);
	fake_server_free(f.server);
}

static gboolean
stop_loop(gpointer data)
{
	*(gboolean *)data = TRUE;
	return G_SOURCE_REMOVE;
}

/* Turns of a blocking main loop in 300 ms */
static guint
idle_turns(GMainContext *context)
{
	gboolean done = FALSE;
	GSource *end = g_timeout_source_new(300);
	g_source_set_callback(end, stop_loop, &done, NULL);
	g_source_attach(end, context);
	guint turns = 0;
	while (!done) {
		g_main_context_iteration(context, TRUE);
		turns++;
	}
	g_source_unref(end);
	return turns;
}

/* A loop that sleeps must still hear the compositor: the source is in it and reads */
static void
assert_still_listening(Fixture *f, GMainContext *context)
{
	g_assert_cmpint(dk_client_status(f->client), ==, DK_STATUS_READY);
	fake_server_switch(f->server, 2);
	for (int i = 0; i < 50 && dk_client_state(f->client)->current != 2; i++) {
		fake_server_pump(f->server, 1);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpuint(dk_client_state(f->client)->current, ==, 2);
}

/*
 * An idle connection lets the main loop sleep: in 300 ms with nothing to read, a blocking turn
 * waits for the timer that ends the test. A source that changed its fd condition in every prepare
 * woke the loop each time, a core at 100 % in the panel (0.1.0): thousands of turns.
 */
static void
test_main_loop_sleeps(void)
{
	Fixture f = { 0 };
	f.server = fake_server_new(TRUE, three);
	f.client = dk_client_new(fake_server_socket(f.server), NULL);
	GMainContext *context = g_main_context_new();
	dk_client_attach(f.client, context);
	for (int i = 0; i < 50 && dk_client_status(f.client) != DK_STATUS_READY; i++) {
		fake_server_pump(f.server, 1);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_READY);
	guint turns = idle_turns(context);
	g_test_message("main loop turns in 300 ms: %u", turns);
	g_assert_cmpuint(turns, <=, 20);
	assert_still_listening(&f, context);
	dk_client_free(f.client);
	f.client = NULL;
	g_main_context_unref(context);
	fake_server_free(f.server);
}

/*
 * After the socket was full (the source then polls for writing too) and has drained, the loop
 * sleeps again: the condition goes back to reading only. A source that forgot what it had set
 * kept polling for writing on a writable socket: a busy loop again.
 */
static void
test_main_loop_sleeps_after_full_socket(void)
{
	Fixture f = { 0 };
	f.server = fake_server_new(TRUE, three);
	f.client = dk_client_new(fake_server_socket(f.server), NULL);
	GMainContext *context = g_main_context_new();
	dk_client_attach(f.client, context);
	for (int i = 0; i < 50 && dk_client_status(f.client) != DK_STATUS_READY; i++) {
		fake_server_pump(f.server, 1);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_READY);
	const GIOCondition reading = G_IO_IN | G_IO_ERR | G_IO_HUP;
	g_assert_cmpuint(dk_client_polls(f.client), ==, reading);
	/* Requests in batches, the server not reading, until the flush in prepare meets EAGAIN and the
	 * source waits for writing too: a full socket on any machine, whatever its buffer */
	uint32_t serial = dk_client_state(f.client)->serial;
	guint sent = 0;
	for (int batch = 0; batch < 400 && !(dk_client_polls(f.client) & G_IO_OUT); batch++) {
		for (int i = 0; i < 1000; i++, sent++) {
			g_assert_true(dk_client_set(f.client, serial, 0));
		}
		g_main_context_iteration(context, FALSE);
	}
	g_test_message("requests until the socket was full: %u", sent);
	g_assert_cmpuint(dk_client_polls(f.client), ==, reading | G_IO_OUT);
	g_assert_cmpint(dk_client_status(f.client), ==, DK_STATUS_READY);
	for (int i = 0; i < 100000 && fake_server_n_set(f.server) < sent; i++) {
		fake_server_pump(f.server, 0);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpuint(fake_server_n_set(f.server), ==, sent);
	for (int i = 0; i < 200; i++) {
		fake_server_pump(f.server, 0);
		g_main_context_iteration(context, FALSE);
	}
	g_assert_cmpuint(dk_client_polls(f.client), ==, reading);
	guint turns = idle_turns(context);
	g_test_message("main loop turns in 300 ms after a full socket: %u", turns);
	g_assert_cmpuint(turns, <=, 20);
	assert_still_listening(&f, context);
	dk_client_free(f.client);
	f.client = NULL;
	g_main_context_unref(context);
	fake_server_free(f.server);
}

int
main(int argc, char **argv)
{
	g_test_init(&argc, &argv, NULL);
	char *runtime = g_dir_make_tmp("dk-test-XXXXXX", NULL);
	g_setenv("XDG_RUNTIME_DIR", runtime, TRUE);
#define ADD(path, fn) g_test_add(path, Fixture, NULL, setup, fn, teardown)
	ADD("/client/state", test_state);
	ADD("/client/delta", test_delta);
	ADD("/client/pending", test_pending);
	ADD("/client/new-keymap", test_new_keymap);
	ADD("/client/layout-out-of-order", test_layout_out_of_order);
	ADD("/client/bad-index-left-out", test_bad_index_left_out);
	ADD("/client/set-checked", test_set_checked);
	ADD("/client/disconnect", test_disconnect);
	ADD("/client/protocol-error", test_protocol_error);
	g_test_add_func("/client/no-protocol", test_no_protocol);
	g_test_add_func("/client/no-display", test_no_display);
	g_test_add_func("/client/main-loop", test_main_loop);
	g_test_add_func("/client/main-loop-sleeps", test_main_loop_sleeps);
	g_test_add_func("/client/main-loop-sleeps-after-full-socket", test_main_loop_sleeps_after_full_socket);
	int rc = g_test_run();
	rmdir(runtime);
	g_free(runtime);
	return rc;
}
