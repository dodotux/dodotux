// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
#include "fake-server.h"
#include <wayland-server.h>
#include "dodo-keyboard-layout-v1-server-protocol.h"

typedef struct {
	char *code, *variant, *name;
} Layout;

struct FakeServer {
	struct wl_display *display;
	struct wl_event_loop *loop;
	const char *socket;
	struct wl_list resources;
	GPtrArray *layouts;
	uint32_t serial, current, previous;
	gboolean locked;
	gboolean renew_on_set;
	guint n_set, n_relative;
};

static void
layout_free(gpointer data)
{
	Layout *layout = data;
	g_free(layout->code);
	g_free(layout->variant);
	g_free(layout->name);
	g_free(layout);
}

static void
take_layouts(FakeServer *server, const char *const *layouts)
{
	g_ptr_array_set_size(server->layouts, 0);
	for (; *layouts; layouts++) {
		char **parts = g_strsplit(*layouts, ":", 3);
		Layout *layout = g_new(Layout, 1);
		layout->code = g_strdup(parts[0]);
		layout->variant = g_strdup(parts[1] ? parts[1] : "");
		layout->name = g_strdup(parts[1] && parts[2] ? parts[2] : "");
		g_strfreev(parts);
		g_ptr_array_add(server->layouts, layout);
	}
}

static void
send_state(FakeServer *server, struct wl_resource *resource)
{
	for (guint i = 0; i < server->layouts->len; i++) {
		Layout *layout = g_ptr_array_index(server->layouts, i);
		dodo_keyboard_layout_v1_send_layout(resource, i, layout->name, layout->code,
			layout->variant);
	}
	dodo_keyboard_layout_v1_send_current(resource, server->current);
	dodo_keyboard_layout_v1_send_previous(resource, server->previous);
	dodo_keyboard_layout_v1_send_locks(resource, 0, 0);
	dodo_keyboard_layout_v1_send_done(resource, server->serial);
}

void
fake_server_switch(FakeServer *server, uint32_t index)
{
	if (index == server->current) {
		return;
	}
	server->previous = server->current;
	server->current = index;
	struct wl_resource *resource;
	wl_resource_for_each(resource, &server->resources) {
		dodo_keyboard_layout_v1_send_current(resource, server->current);
		dodo_keyboard_layout_v1_send_previous(resource, server->previous);
		dodo_keyboard_layout_v1_send_done(resource, server->serial);
	}
}

static void
renew(FakeServer *server)
{
	server->serial++;
	server->current = server->previous = 0;
	struct wl_resource *resource;
	wl_resource_for_each(resource, &server->resources) {
		send_state(server, resource);
	}
}

static void
handle_set(struct wl_client *client, struct wl_resource *resource, uint32_t serial,
		uint32_t index)
{
	FakeServer *server = wl_resource_get_user_data(resource);
	server->n_set++;
	if (server->locked || serial != server->serial) {
		return;
	}
	if (server->renew_on_set) {
		renew(server);
		return;
	}
	if (index >= server->layouts->len) {
		wl_resource_post_error(resource, DODO_KEYBOARD_LAYOUT_V1_ERROR_INVALID_INDEX,
			"no layout %u", index);
		return;
	}
	fake_server_switch(server, index);
}

static void
handle_set_relative(struct wl_client *client, struct wl_resource *resource, uint32_t how)
{
	FakeServer *server = wl_resource_get_user_data(resource);
	server->n_relative++;
	guint n = server->layouts->len;
	if (server->locked || n < 2) {
		return;
	}
	if (server->renew_on_set) {
		renew(server);
	}
	switch (how) {
	case DODO_KEYBOARD_LAYOUT_V1_HOW_LAST:
		fake_server_switch(server, server->previous);
		break;
	case DODO_KEYBOARD_LAYOUT_V1_HOW_NEXT:
		fake_server_switch(server, (server->current + 1) % n);
		break;
	case DODO_KEYBOARD_LAYOUT_V1_HOW_PREV:
		fake_server_switch(server, (server->current + n - 1) % n);
		break;
	default:
		wl_resource_post_error(resource, DODO_KEYBOARD_LAYOUT_V1_ERROR_INVALID_HOW,
			"no how %u", how);
	}
}

static void
handle_destroy(struct wl_client *client, struct wl_resource *resource)
{
	wl_resource_destroy(resource);
}

static const struct dodo_keyboard_layout_v1_interface keyboard_impl = {
	.set = handle_set,
	.set_relative = handle_set_relative,
	.destroy = handle_destroy,
};

static void
keyboard_destroyed(struct wl_resource *resource)
{
	wl_list_remove(wl_resource_get_link(resource));
}

static void
handle_get_keyboard(struct wl_client *client, struct wl_resource *manager, uint32_t id,
		struct wl_resource *seat)
{
	FakeServer *server = wl_resource_get_user_data(manager);
	struct wl_resource *resource = wl_resource_create(client,
		&dodo_keyboard_layout_v1_interface, wl_resource_get_version(manager), id);
	wl_resource_set_implementation(resource, &keyboard_impl, server, keyboard_destroyed);
	wl_list_insert(&server->resources, wl_resource_get_link(resource));
	send_state(server, resource);
}

static const struct dodo_keyboard_layout_manager_v1_interface manager_impl = {
	.get_keyboard = handle_get_keyboard,
	.destroy = handle_destroy,
};

static void
bind_manager(struct wl_client *client, void *data, uint32_t version, uint32_t id)
{
	struct wl_resource *resource = wl_resource_create(client,
		&dodo_keyboard_layout_manager_v1_interface, version, id);
	wl_resource_set_implementation(resource, &manager_impl, data, NULL);
}

static void
seat_release(struct wl_client *client, struct wl_resource *resource)
{
	wl_resource_destroy(resource);
}

static const struct wl_seat_interface seat_impl = {
	.release = seat_release,
};

static void
bind_seat(struct wl_client *client, void *data, uint32_t version, uint32_t id)
{
	struct wl_resource *resource = wl_resource_create(client, &wl_seat_interface, version, id);
	wl_resource_set_implementation(resource, &seat_impl, data, NULL);
	wl_seat_send_capabilities(resource, WL_SEAT_CAPABILITY_KEYBOARD);
}

FakeServer *
fake_server_new(gboolean with_manager, const char *const *layouts)
{
	FakeServer *server = g_new0(FakeServer, 1);
	server->display = wl_display_create();
	server->loop = wl_display_get_event_loop(server->display);
	server->socket = wl_display_add_socket_auto(server->display);
	g_assert_nonnull(server->socket);
	wl_list_init(&server->resources);
	server->layouts = g_ptr_array_new_with_free_func(layout_free);
	take_layouts(server, layouts);
	wl_global_create(server->display, &wl_seat_interface, 1, server, bind_seat);
	if (with_manager) {
		wl_global_create(server->display, &dodo_keyboard_layout_manager_v1_interface, 1,
			server, bind_manager);
	}
	return server;
}

void
fake_server_free(FakeServer *server)
{
	wl_display_destroy_clients(server->display);
	wl_display_destroy(server->display);
	g_ptr_array_unref(server->layouts);
	g_free(server);
}

const char *
fake_server_socket(FakeServer *server)
{
	return server->socket;
}

void
fake_server_pump(FakeServer *server, int timeout_ms)
{
	wl_display_flush_clients(server->display);
	wl_event_loop_dispatch(server->loop, timeout_ms);
	wl_display_flush_clients(server->display);
}

void
fake_server_set_locked(FakeServer *server, gboolean locked)
{
	server->locked = locked;
}

void
fake_server_new_keymap(FakeServer *server, const char *const *layouts)
{
	take_layouts(server, layouts);
	renew(server);
}

void
fake_server_set_renew_on_set(FakeServer *server, gboolean renew)
{
	server->renew_on_set = renew;
}

#define EACH(call) do { \
	struct wl_resource *resource; \
	wl_resource_for_each(resource, &server->resources) { call; } \
} while (0)

void
fake_server_send_layout(FakeServer *server, uint32_t index, const char *name, const char *code,
		const char *variant)
{
	EACH(dodo_keyboard_layout_v1_send_layout(resource, index, name, code, variant));
}

void
fake_server_send_current(FakeServer *server, uint32_t index)
{
	EACH(dodo_keyboard_layout_v1_send_current(resource, index));
}

void
fake_server_send_previous(FakeServer *server, uint32_t index)
{
	EACH(dodo_keyboard_layout_v1_send_previous(resource, index));
}

void
fake_server_send_locks(FakeServer *server, uint32_t caps, uint32_t num)
{
	EACH(dodo_keyboard_layout_v1_send_locks(resource, caps, num));
}

void
fake_server_send_done(FakeServer *server, uint32_t serial)
{
	EACH(dodo_keyboard_layout_v1_send_done(resource, serial));
}

void
fake_server_post_error(FakeServer *server)
{
	EACH(wl_resource_post_error(resource, DODO_KEYBOARD_LAYOUT_V1_ERROR_INVALID_INDEX,
		"a test ends the connection"));
}

void
fake_server_disconnect(FakeServer *server)
{
	wl_display_destroy_clients(server->display);
}

guint
fake_server_n_set(FakeServer *server)
{
	return server->n_set;
}

guint
fake_server_n_relative(FakeServer *server)
{
	return server->n_relative;
}

guint
fake_server_n_clients(FakeServer *server)
{
	return (guint)wl_list_length(&server->resources);
}
