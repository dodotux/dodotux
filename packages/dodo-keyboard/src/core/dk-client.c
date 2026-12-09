// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
#include "dk-client.h"
#include "dk-client-private.h"
#include <errno.h>
#include <poll.h>
#include <string.h>
#include <wayland-client.h>
#include "dodo-keyboard-layout-v1-client-protocol.h"

#define MANAGER_VERSION 1

typedef struct {
	GSource base;
	DkClient *client;
	gpointer tag;
	/* What the main loop polls the fd for now: changed only when it differs, as GLib wakes the
	 * loop on every change, and a change in each prepare kept the loop from ever sleeping */
	GIOCondition events;
	gboolean reading;
	gboolean failed;
} DkSource;

struct DkClient {
	struct wl_display *display;
	struct wl_registry *registry;
	struct wl_seat *seat;
	struct dodo_keyboard_layout_manager_v1 *manager;
	struct dodo_keyboard_layout_v1 *keyboard;
	struct wl_callback *globals_done;
	struct wl_callback *sync;
	gboolean synced;
	DkStatus status;
	/* The events since the last done; the layouts stay until a full state starts anew */
	DkState pending;
	DkState *state;
	DkChanged changed;
	gpointer changed_data;
	DkSource *source;
};

G_DEFINE_QUARK(dk-error-quark, dk_error)

static void
clear_layouts(DkState *state)
{
	for (guint i = 0; i < state->n_layouts; i++) {
		g_free(state->layouts[i].name);
		g_free(state->layouts[i].code);
		g_free(state->layouts[i].variant);
	}
	g_clear_pointer(&state->layouts, g_free);
	state->n_layouts = 0;
}

static void
state_free(DkState *state)
{
	if (state) {
		clear_layouts(state);
		g_free(state);
	}
}

static DkState *
state_copy(const DkState *from)
{
	DkState *to = g_new(DkState, 1);
	*to = *from;
	to->layouts = g_new(DkLayout, from->n_layouts);
	for (guint i = 0; i < from->n_layouts; i++) {
		to->layouts[i].name = g_strdup(from->layouts[i].name);
		to->layouts[i].code = g_strdup(from->layouts[i].code);
		to->layouts[i].variant = g_strdup(from->layouts[i].variant);
	}
	return to;
}

static void
notify(DkClient *client)
{
	if (client->changed) {
		client->changed(client, client->changed_data);
	}
}

static void
set_status(DkClient *client, DkStatus status)
{
	if (client->status == status) {
		return;
	}
	client->status = status;
	if (status != DK_STATUS_READY) {
		g_clear_pointer(&client->state, state_free);
	}
	notify(client);
}

static gboolean
gone(DkClient *client)
{
	set_status(client, DK_STATUS_GONE);
	return FALSE;
}

static void
handle_layout(void *data, struct dodo_keyboard_layout_v1 *keyboard, uint32_t index,
		const char *name, const char *code, const char *variant)
{
	DkClient *client = data;
	DkState *pending = &client->pending;
	if (index == 0) {
		clear_layouts(pending);
	}
	/* Layouts come in index order from 0; another one is a compositor's bug, left out */
	if (index != pending->n_layouts) {
		g_warning("dodo-keyboard: layout %u out of order, expected %u", index,
			pending->n_layouts);
		return;
	}
	pending->layouts = g_renew(DkLayout, pending->layouts, pending->n_layouts + 1);
	pending->layouts[index] = (DkLayout){
		.name = g_strdup(name),
		.code = g_strdup(code),
		.variant = g_strdup(variant),
	};
	pending->n_layouts++;
}

static void
handle_current(void *data, struct dodo_keyboard_layout_v1 *keyboard, uint32_t index)
{
	DkClient *client = data;
	client->pending.current = index;
}

static void
handle_previous(void *data, struct dodo_keyboard_layout_v1 *keyboard, uint32_t index)
{
	DkClient *client = data;
	client->pending.previous = index;
}

static void
handle_locks(void *data, struct dodo_keyboard_layout_v1 *keyboard, uint32_t caps, uint32_t num)
{
	DkClient *client = data;
	client->pending.caps = caps != 0;
	client->pending.num = num != 0;
}

static void
handle_done(void *data, struct dodo_keyboard_layout_v1 *keyboard, uint32_t serial)
{
	DkClient *client = data;
	DkState *pending = &client->pending;
	pending->serial = serial;
	/* A state whose indices name no layout is a compositor's bug: the last good one stays */
	if (pending->n_layouts == 0 || pending->current >= pending->n_layouts
			|| pending->previous >= pending->n_layouts) {
		g_warning("dodo-keyboard: a state with %u layouts, current %u, previous %u left out",
			pending->n_layouts, pending->current, pending->previous);
		return;
	}
	g_clear_pointer(&client->state, state_free);
	client->state = state_copy(pending);
	client->status = DK_STATUS_READY;
	notify(client);
}

static const struct dodo_keyboard_layout_v1_listener keyboard_listener = {
	.layout = handle_layout,
	.current = handle_current,
	.previous = handle_previous,
	.locks = handle_locks,
	.done = handle_done,
};

static void
handle_global(void *data, struct wl_registry *registry, uint32_t name, const char *interface,
		uint32_t version)
{
	DkClient *client = data;
	if (!client->manager
			&& strcmp(interface, dodo_keyboard_layout_manager_v1_interface.name) == 0) {
		client->manager = wl_registry_bind(registry, name,
			&dodo_keyboard_layout_manager_v1_interface, MANAGER_VERSION);
	} else if (!client->seat && strcmp(interface, wl_seat_interface.name) == 0) {
		client->seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
	}
}

static void
handle_global_remove(void *data, struct wl_registry *registry, uint32_t name)
{
}

static const struct wl_registry_listener registry_listener = {
	.global = handle_global,
	.global_remove = handle_global_remove,
};

static void
handle_globals_done(void *data, struct wl_callback *callback, uint32_t unused)
{
	DkClient *client = data;
	wl_callback_destroy(callback);
	client->globals_done = NULL;
	if (!client->manager || !client->seat) {
		set_status(client, DK_STATUS_NO_PROTOCOL);
		return;
	}
	client->keyboard = dodo_keyboard_layout_manager_v1_get_keyboard(client->manager,
		client->seat);
	dodo_keyboard_layout_v1_add_listener(client->keyboard, &keyboard_listener, client);
}

static const struct wl_callback_listener globals_done_listener = {
	.done = handle_globals_done,
};

DkClient *
dk_client_new(const char *display_name, GError **error)
{
	struct wl_display *display = wl_display_connect(display_name);
	if (!display) {
		g_set_error(error, DK_ERROR, DK_ERROR_NO_DISPLAY, "no Wayland compositor to connect to");
		return NULL;
	}
	DkClient *client = g_new0(DkClient, 1);
	client->display = display;
	client->status = DK_STATUS_CONNECTING;
	client->registry = wl_display_get_registry(display);
	wl_registry_add_listener(client->registry, &registry_listener, client);
	/* Every global is announced before the answer to this */
	client->globals_done = wl_display_sync(display);
	wl_callback_add_listener(client->globals_done, &globals_done_listener, client);
	return client;
}

void
dk_client_free(DkClient *client)
{
	if (!client) {
		return;
	}
	if (client->source) {
		GSource *source = &client->source->base;
		client->source->client = NULL;
		client->source = NULL;
		g_source_destroy(source);
		g_source_unref(source);
	}
	g_clear_pointer(&client->sync, wl_callback_destroy);
	g_clear_pointer(&client->globals_done, wl_callback_destroy);
	g_clear_pointer(&client->keyboard, dodo_keyboard_layout_v1_destroy);
	g_clear_pointer(&client->manager, dodo_keyboard_layout_manager_v1_destroy);
	g_clear_pointer(&client->seat, wl_seat_destroy);
	g_clear_pointer(&client->registry, wl_registry_destroy);
	wl_display_flush(client->display);
	wl_display_disconnect(client->display);
	clear_layouts(&client->pending);
	state_free(client->state);
	g_free(client);
}

DkStatus
dk_client_status(DkClient *client)
{
	return client->status;
}

const DkState *
dk_client_state(DkClient *client)
{
	return client->state;
}

void
dk_client_set_changed(DkClient *client, DkChanged changed, gpointer data)
{
	client->changed = changed;
	client->changed_data = data;
}

gboolean
dk_client_set(DkClient *client, uint32_t serial, uint32_t index)
{
	const DkState *state = client->state;
	if (!state || serial != state->serial || index >= state->n_layouts) {
		return FALSE;
	}
	dodo_keyboard_layout_v1_set(client->keyboard, serial, index);
	return TRUE;
}

gboolean
dk_client_relative(DkClient *client, DkHow how)
{
	if (!client->state) {
		return FALSE;
	}
	dodo_keyboard_layout_v1_set_relative(client->keyboard, how);
	return TRUE;
}

gboolean
dk_client_iterate(DkClient *client, int timeout_ms)
{
	struct wl_display *display = client->display;
	if (client->status == DK_STATUS_GONE) {
		return FALSE;
	}
	while (wl_display_prepare_read(display) != 0) {
		if (wl_display_dispatch_pending(display) < 0) {
			return gone(client);
		}
	}
	struct pollfd fd = { .fd = wl_display_get_fd(display), .events = POLLIN };
	if (wl_display_flush(display) < 0) {
		/* A full socket is EAGAIN on a working display; a display that failed reports its own
		 * error as errno, EAGAIN too when a request could not be queued (libwayland < 1.23) */
		if (errno != EAGAIN || wl_display_get_error(display) != 0) {
			wl_display_cancel_read(display);
			return gone(client);
		}
		fd.events |= POLLOUT;
	}
	int n = poll(&fd, 1, timeout_ms);
	if (n > 0 && (fd.revents & (POLLIN | POLLERR | POLLHUP))) {
		if (wl_display_read_events(display) < 0) {
			return gone(client);
		}
	} else {
		wl_display_cancel_read(display);
	}
	if (wl_display_dispatch_pending(display) < 0) {
		return gone(client);
	}
	return client->status != DK_STATUS_GONE;
}

/* Milliseconds left until deadline (monotonic µs), never below 0 */
static int
left_ms(gint64 deadline)
{
	gint64 left = deadline - g_get_monotonic_time();
	return left > 0 ? (int)((left + 999) / 1000) : 0;
}

gboolean
dk_client_wait_ready(DkClient *client, int timeout_ms, GError **error)
{
	gint64 deadline = g_get_monotonic_time() + (gint64)timeout_ms * 1000;
	while (client->status == DK_STATUS_CONNECTING) {
		int left = left_ms(deadline);
		if (left == 0) {
			g_set_error(error, DK_ERROR, DK_ERROR_TIMEOUT,
				"the compositor sent no keyboard layouts in %d ms", timeout_ms);
			return FALSE;
		}
		dk_client_iterate(client, left);
	}
	switch (client->status) {
	case DK_STATUS_READY:
		return TRUE;
	case DK_STATUS_NO_PROTOCOL:
		g_set_error(error, DK_ERROR, DK_ERROR_NO_PROTOCOL,
			"the compositor does not offer dodo_keyboard_layout_manager_v1");
		return FALSE;
	default:
		g_set_error(error, DK_ERROR, DK_ERROR_GONE, "the connection to the compositor broke");
		return FALSE;
	}
}

static void
handle_sync(void *data, struct wl_callback *callback, uint32_t unused)
{
	DkClient *client = data;
	wl_callback_destroy(callback);
	client->sync = NULL;
	client->synced = TRUE;
}

static const struct wl_callback_listener sync_listener = {
	.done = handle_sync,
};

gboolean
dk_client_sync(DkClient *client, int timeout_ms, GError **error)
{
	gint64 deadline = g_get_monotonic_time() + (gint64)timeout_ms * 1000;
	g_clear_pointer(&client->sync, wl_callback_destroy);
	client->synced = FALSE;
	client->sync = wl_display_sync(client->display);
	wl_callback_add_listener(client->sync, &sync_listener, client);
	while (!client->synced) {
		if (client->status == DK_STATUS_GONE) {
			g_set_error(error, DK_ERROR, DK_ERROR_GONE, "the connection to the compositor broke");
			return FALSE;
		}
		int left = left_ms(deadline);
		if (left == 0) {
			g_set_error(error, DK_ERROR, DK_ERROR_TIMEOUT,
				"the compositor did not answer in %d ms", timeout_ms);
			return FALSE;
		}
		dk_client_iterate(client, left);
	}
	return TRUE;
}

/*
 * The GLib source: prepare reads like dk_client_iterate does, the main loop polls, check reads
 * or cancels, dispatch handles the events.
 */
static gboolean
source_prepare(GSource *base, gint *timeout)
{
	DkSource *source = (DkSource *)base;
	struct wl_display *display = source->client->display;
	*timeout = -1;
	if (source->reading) {
		return FALSE;
	}
	if (wl_display_prepare_read(display) != 0) {
		return TRUE;
	}
	source->reading = TRUE;
	GIOCondition want = G_IO_IN | G_IO_ERR | G_IO_HUP;
	if (wl_display_flush(display) < 0) {
		if (errno != EAGAIN || wl_display_get_error(display) != 0) {
			wl_display_cancel_read(display);
			source->reading = FALSE;
			source->failed = TRUE;
			return TRUE;
		}
		want |= G_IO_OUT;
	}
	if (want != source->events) {
		g_source_modify_unix_fd(base, source->tag, want);
		source->events = want;
	}
	return FALSE;
}

static gboolean
source_check(GSource *base)
{
	DkSource *source = (DkSource *)base;
	if (!source->reading) {
		return source->failed;
	}
	source->reading = FALSE;
	GIOCondition got = g_source_query_unix_fd(base, source->tag);
	if (got & (G_IO_IN | G_IO_ERR | G_IO_HUP)) {
		if (wl_display_read_events(source->client->display) < 0) {
			source->failed = TRUE;
		}
		return TRUE;
	}
	wl_display_cancel_read(source->client->display);
	return FALSE;
}

static gboolean
source_dispatch(GSource *base, GSourceFunc callback, gpointer data)
{
	DkSource *source = (DkSource *)base;
	DkClient *client = source->client;
	if (source->failed || wl_display_dispatch_pending(client->display) < 0) {
		/* The client lives on without a connection: its source ends here */
		client->source = NULL;
		source->client = NULL;
		/* The client's own reference; the main loop keeps its own until the removal */
		g_source_unref(base);
		gone(client);
		return G_SOURCE_REMOVE;
	}
	return G_SOURCE_CONTINUE;
}

static void
source_finalize(GSource *base)
{
	DkSource *source = (DkSource *)base;
	if (source->reading && source->client) {
		wl_display_cancel_read(source->client->display);
	}
}

GIOCondition
dk_client_polls(DkClient *client)
{
	return client->source ? client->source->events : 0;
}

static GSourceFuncs source_funcs = {
	.prepare = source_prepare,
	.check = source_check,
	.dispatch = source_dispatch,
	.finalize = source_finalize,
};

void
dk_client_attach(DkClient *client, GMainContext *context)
{
	g_return_if_fail(!client->source);
	DkSource *source = (DkSource *)g_source_new(&source_funcs, sizeof(DkSource));
	source->client = client;
	source->events = G_IO_IN | G_IO_ERR | G_IO_HUP;
	source->tag = g_source_add_unix_fd(&source->base, wl_display_get_fd(client->display),
		source->events);
	g_source_set_name(&source->base, "dodo-keyboard");
	client->source = source;
	g_source_attach(&source->base, context);
}
