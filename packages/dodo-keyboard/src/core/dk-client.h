/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright (C) 2026 The Dodotux authors */
/*
 * A client of dodo_keyboard_layout_v1 on a Wayland connection of its own, without GTK.
 *
 * The state a client sees is the one of the last done: events before it are kept aside, so a
 * caller never sees half a change. The connection is the client's own, never a toolkit's: a
 * protocol error ends this connection only, never the program around it (a panel).
 *
 * Nothing blocks unless asked: dk_client_iterate waits at most the time it is given, and
 * dk_client_attach drives the client from a GLib main loop.
 */
#ifndef DK_CLIENT_H
#define DK_CLIENT_H

#include <glib.h>
#include <stdint.h>

G_BEGIN_DECLS

#define DK_ERROR (dk_error_quark())
GQuark dk_error_quark(void);

typedef enum {
	DK_ERROR_NO_DISPLAY,  /* no Wayland compositor to connect to */
	DK_ERROR_NO_PROTOCOL, /* the compositor does not offer dodo_keyboard_layout_manager_v1 */
	DK_ERROR_GONE,        /* the connection broke or the compositor ended it */
	DK_ERROR_TIMEOUT,     /* no answer in time */
} DkError;

typedef enum {
	DK_STATUS_CONNECTING, /* no state yet */
	DK_STATUS_READY,      /* a state: dk_client_state gives it */
	DK_STATUS_NO_PROTOCOL,
	DK_STATUS_GONE,
} DkStatus;

typedef enum {
	DK_HOW_LAST = 0,
	DK_HOW_NEXT = 1,
	DK_HOW_PREV = 2,
} DkHow;

typedef struct {
	char *name;    /* from the keymap, may be empty */
	char *code;    /* XKB layout code, empty when unknown */
	char *variant; /* XKB variant, empty for the default */
} DkLayout;

typedef struct {
	uint32_t serial; /* the keymap the indices belong to */
	guint n_layouts;
	DkLayout *layouts;
	uint32_t current;
	uint32_t previous; /* equal to current: nothing to go back to */
	gboolean caps;
	gboolean num;
} DkState;

typedef struct DkClient DkClient;

/* Called after every change of the state or of the status; it must not free the client */
typedef void (*DkChanged)(DkClient *client, gpointer data);

/*
 * Connects to display_name (NULL: $WAYLAND_DISPLAY) and asks for the globals; the answer comes
 * with the next iterations. NULL and DK_ERROR_NO_DISPLAY when there is no compositor.
 */
DkClient *dk_client_new(const char *display_name, GError **error);
void dk_client_free(DkClient *client);

DkStatus dk_client_status(DkClient *client);
/* The state of the last done, or NULL before the first one and once the client is gone */
const DkState *dk_client_state(DkClient *client);
void dk_client_set_changed(DkClient *client, DkChanged changed, gpointer data);

/*
 * Switches to the layout index of the keymap serial. Refused (FALSE, nothing sent) when there is
 * no state, the serial is not the one of the state, or the index is not one of its layouts:
 * a request the compositor would end the connection for is never sent.
 */
gboolean dk_client_set(DkClient *client, uint32_t serial, uint32_t index);
/* FALSE, nothing sent, when there is no state */
gboolean dk_client_relative(DkClient *client, DkHow how);

/*
 * One round of the connection: sends what is queued, waits for events at most timeout_ms
 * (0: not at all, -1: no limit), handles what came. FALSE once the client is gone.
 */
gboolean dk_client_iterate(DkClient *client, int timeout_ms);

/*
 * Waits until the client has a state or knows it never will: TRUE with a state; FALSE with
 * DK_ERROR_NO_PROTOCOL, DK_ERROR_GONE or DK_ERROR_TIMEOUT.
 */
gboolean dk_client_wait_ready(DkClient *client, int timeout_ms, GError **error);

/*
 * Waits until the compositor has handled every request sent so far and the events they caused
 * have been handled here. FALSE with DK_ERROR_GONE or DK_ERROR_TIMEOUT.
 */
gboolean dk_client_sync(DkClient *client, int timeout_ms, GError **error);

/* Drives the client from context (NULL: the default one); the source is removed by dk_client_free */
void dk_client_attach(DkClient *client, GMainContext *context);

G_END_DECLS

#endif /* DK_CLIENT_H */
