// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
/*
 * The keyboard layout as a key on an xfce4-panel: the short label of the layout in use in a key
 * outline, filled with the panel's text colour while Caps Lock is on (the letters then show the
 * panel through the fill). A click goes back to the previous layout; a right click lists all of
 * them (with Ctrl, the panel's own menu of the plugin). Without the compositor's protocol the key
 * is hidden. It lives in the panel's process and talks to the compositor on a connection of its
 * own, so a protocol error can end the indicator, never the panel.
 *
 * With G_MESSAGES_DEBUG=dodo-keyboard it logs what it shows and what is chosen: "shown EN",
 * "shown RU caps", "hidden", "list of 3", "chose 1".
 */
#include <gtk/gtk.h>
#include <math.h>
#include <libxfce4panel/libxfce4panel.h>
#include "dk-client.h"
#include "dk-label.h"

#define PAD 4
#define RADIUS 3.0

typedef struct {
	XfcePanelPlugin *plugin;
	GtkWidget *button;
	GtkWidget *key;
	GtkWidget *menu;
	guint menu_idle;
	uint32_t menu_serial;
	DkClient *client;
	char *label;
	gboolean caps;
	gboolean shown;
} Indicator;

static void
rounded_rect(cairo_t *cr, double x, double y, double w, double h, double r)
{
	cairo_new_sub_path(cr);
	cairo_arc(cr, x + w - r, y + r, r, -G_PI / 2, 0);
	cairo_arc(cr, x + w - r, y + h - r, r, 0, G_PI / 2);
	cairo_arc(cr, x + r, y + h - r, r, G_PI / 2, G_PI);
	cairo_arc(cr, x + r, y + r, r, G_PI, 3 * G_PI / 2);
	cairo_close_path(cr);
}

static gboolean
draw_key(GtkWidget *widget, cairo_t *cr, Indicator *ind)
{
	if (!ind->label) {
		return FALSE;
	}
	GtkStyleContext *style = gtk_widget_get_style_context(widget);
	GdkRGBA fg;
	gtk_style_context_get_color(style, gtk_style_context_get_state(style), &fg);
	PangoLayout *layout = gtk_widget_create_pango_layout(widget, ind->label);
	int tw, th;
	pango_layout_get_pixel_size(layout, &tw, &th);
	int width = gtk_widget_get_allocated_width(widget);
	int height = gtk_widget_get_allocated_height(widget);
	double kh = MIN(height - 2, th + 2);
	double kw = MAX(tw + 2 * PAD, kh);
	double x = floor((width - kw) / 2), y = floor((height - kh) / 2);

	/* In a group, so that the letters can cut through the fill to the panel */
	cairo_push_group(cr);
	gdk_cairo_set_source_rgba(cr, &fg);
	rounded_rect(cr, x + 0.5, y + 0.5, kw - 1, kh - 1, RADIUS);
	if (ind->caps) {
		cairo_fill(cr);
		cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
	} else {
		cairo_set_line_width(cr, 1);
		cairo_stroke(cr);
	}
	cairo_move_to(cr, x + (kw - tw) / 2, y + (kh - th) / 2);
	pango_cairo_show_layout(cr, layout);
	cairo_pop_group_to_source(cr);
	cairo_paint(cr);
	g_object_unref(layout);
	return FALSE;
}

static void
fit_key(Indicator *ind)
{
	PangoLayout *layout = gtk_widget_create_pango_layout(ind->key, ind->label ? ind->label : "EN");
	int tw, th;
	pango_layout_get_pixel_size(layout, &tw, &th);
	g_object_unref(layout);
	gtk_widget_set_size_request(ind->key, MAX(tw + 2 * PAD, th + 2) + 2, -1);
}

static gboolean
destroy_menu(gpointer data)
{
	Indicator *ind = data;
	ind->menu_idle = 0;
	g_clear_pointer(&ind->menu, gtk_widget_destroy);
	return G_SOURCE_REMOVE;
}

static void
show(Indicator *ind, const DkState *state)
{
	char *label = dk_label(state, state->current);
	gboolean same = ind->shown && ind->caps == state->caps && g_strcmp0(label, ind->label) == 0;
	g_free(ind->label);
	ind->label = label;
	ind->caps = state->caps;
	/* Every time: a new keymap may give the same label to a layout of another name */
	const char *name = state->layouts[state->current].name;
	gtk_widget_set_tooltip_text(ind->button, *name ? name : label);
	if (same) {
		return;
	}
	ind->shown = TRUE;
	g_debug("shown %s%s", label, state->caps ? " caps" : "");
	fit_key(ind);
	gtk_widget_show(ind->button);
	gtk_widget_queue_draw(ind->key);
}

static void
hide(Indicator *ind)
{
	if (ind->menu) {
		gtk_menu_shell_cancel(GTK_MENU_SHELL(ind->menu));
	}
	gtk_widget_hide(ind->button);
	if (ind->shown || !ind->label) {
		g_debug("hidden");
	}
	ind->shown = FALSE;
	g_clear_pointer(&ind->label, g_free);
}

static void
changed(DkClient *client, gpointer data)
{
	Indicator *ind = data;
	const DkState *state = dk_client_state(client);
	if (!state) {
		if (dk_client_status(client) != DK_STATUS_CONNECTING) {
			hide(ind);
		}
		return;
	}
	/* A list built for a replaced keymap names other layouts now */
	if (ind->menu && state->serial != ind->menu_serial) {
		gtk_menu_shell_cancel(GTK_MENU_SHELL(ind->menu));
	}
	show(ind, state);
}

static void
clicked(GtkButton *button, Indicator *ind)
{
	dk_client_relative(ind->client, DK_HOW_LAST);
}

static void
item_activated(GtkMenuItem *item, Indicator *ind)
{
	guint index = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(item), "dodo-keyboard-index"));
	g_debug("chose %u", index);
	/* Refused by the core when the keymap was replaced since the list was made */
	dk_client_set(ind->client, ind->menu_serial, index);
}

static void
menu_deactivated(GtkMenuShell *menu, Indicator *ind)
{
	/* After the item's activate, which comes later than this */
	if (!ind->menu_idle) {
		ind->menu_idle = g_idle_add(destroy_menu, ind);
	}
}

static void
popup_list(Indicator *ind, GdkEventButton *event)
{
	const DkState *state = dk_client_state(ind->client);
	if (!state) {
		return;
	}
	g_clear_handle_id(&ind->menu_idle, g_source_remove);
	g_clear_pointer(&ind->menu, gtk_widget_destroy);
	GtkWidget *menu = gtk_menu_new();
	for (guint i = 0; i < state->n_layouts; i++) {
		const DkLayout *layout = &state->layouts[i];
		char *label = dk_label(state, i);
		GtkWidget *item = gtk_check_menu_item_new_with_label(*layout->name ? layout->name
			: label);
		gtk_check_menu_item_set_draw_as_radio(GTK_CHECK_MENU_ITEM(item), TRUE);
		gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), i == state->current);
		g_object_set_data(G_OBJECT(item), "dodo-keyboard-index", GUINT_TO_POINTER(i));
		g_signal_connect(item, "activate", G_CALLBACK(item_activated), ind);
		gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
		g_free(label);
	}
	/* Attached, so that a theme styles it as the panel's (GTK 3 styles a menu by its widget) */
	gtk_menu_attach_to_widget(GTK_MENU(menu), ind->button, NULL);
	ind->menu = menu;
	ind->menu_serial = state->serial;
	g_signal_connect(menu, "deactivate", G_CALLBACK(menu_deactivated), ind);
	gtk_widget_show_all(menu);
	g_debug("list of %u", state->n_layouts);
	xfce_panel_plugin_popup_menu(ind->plugin, GTK_MENU(menu), ind->button, (GdkEvent *)event);
}

static gboolean
button_pressed(GtkWidget *widget, GdkEventButton *event, Indicator *ind)
{
	if (event->type != GDK_BUTTON_PRESS || event->button != 3
			|| (event->state & GDK_CONTROL_MASK)) {
		return FALSE;
	}
	popup_list(ind, event);
	return TRUE;
}

static gboolean
size_changed(XfcePanelPlugin *plugin, gint size, Indicator *ind)
{
	fit_key(ind);
	return TRUE;
}

static void
free_data(XfcePanelPlugin *plugin, Indicator *ind)
{
	dk_client_free(ind->client);
	/* GTK emits deactivate while it destroys an open menu: that must not queue an idle on ind */
	if (ind->menu) {
		g_signal_handlers_disconnect_by_data(ind->menu, ind);
	}
	g_clear_handle_id(&ind->menu_idle, g_source_remove);
	g_clear_pointer(&ind->menu, gtk_widget_destroy);
	g_free(ind->label);
	g_free(ind);
}

static void
construct(XfcePanelPlugin *plugin)
{
	Indicator *ind = g_new0(Indicator, 1);
	ind->plugin = plugin;
	xfce_panel_plugin_set_small(plugin, TRUE);
	ind->button = xfce_panel_create_button();
	/* Hidden until the compositor has told the layouts */
	gtk_widget_set_no_show_all(ind->button, TRUE);
	ind->key = gtk_drawing_area_new();
	gtk_container_add(GTK_CONTAINER(ind->button), ind->key);
	gtk_container_add(GTK_CONTAINER(plugin), ind->button);
	gtk_widget_show(ind->key);
	g_signal_connect(ind->key, "draw", G_CALLBACK(draw_key), ind);
	g_signal_connect(ind->button, "clicked", G_CALLBACK(clicked), ind);
	g_signal_connect(ind->button, "button-press-event", G_CALLBACK(button_pressed), ind);
	g_signal_connect(plugin, "size-changed", G_CALLBACK(size_changed), ind);
	g_signal_connect(plugin, "free-data", G_CALLBACK(free_data), ind);

	GError *error = NULL;
	ind->client = dk_client_new(NULL, &error);
	if (!ind->client) {
		g_message("%s", error->message);
		g_error_free(error);
		hide(ind);
		return;
	}
	dk_client_set_changed(ind->client, changed, ind);
	dk_client_attach(ind->client, NULL);
}

XFCE_PANEL_PLUGIN_REGISTER(construct);
