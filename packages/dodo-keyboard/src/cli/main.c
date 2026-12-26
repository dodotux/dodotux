// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
/*
 * dodo-keyboard: read and switch the keyboard layout of a compositor that offers
 * dodo_keyboard_layout_v1.
 *
 *   dodo-keyboard get          the layouts, one per line, fields split by tabs:
 *                              index, mark (current, previous or -), label, code, variant, name
 *   dodo-keyboard set N        switch to layout N
 *   dodo-keyboard last|next|prev
 *   dodo-keyboard menu         a pipe menu of the layouts for Atoll; when they cannot be read, a
 *                              menu that says so, as Atoll shows nothing for an answer with no menu
 *
 * A switch prints the line of the layout in use after it, as the compositor tells it.
 * Exit status: 0 done; 1 set N not done as asked: there is no layout N, the compositor did not
 * switch to it (the session may be locked), or a new keymap came meanwhile. A new keymap is a
 * known limit: N may name another layout now and the switch may have been made in the old keymap
 * first, so read the layouts with get before setting again; 2 could not do it (no compositor, no
 * protocol, a broken connection, no answer in time, wrong arguments). last, next and prev are
 * done once the compositor has handled them: they carry no serial and name no layout, so what
 * they lead to is the compositor's to tell (nothing, under the lock or with no layout to go to).
 */
#include <glib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "dk-client.h"
#include "dk-label.h"

#define TIMEOUT_MS 2000

static void
print_layout(const DkState *state, guint i)
{
	const DkLayout *layout = &state->layouts[i];
	const char *mark = i == state->current ? "current"
		: i == state->previous ? "previous" : "-";
	char *label = dk_label(state, i);
	printf("%u\t%s\t%s\t%s\t%s\t%s\n", i, mark, label, layout->code, layout->variant,
		layout->name);
	g_free(label);
}

static void
print_menu(const DkState *state)
{
	printf("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<openbox_pipe_menu>\n");
	for (guint i = 0; i < state->n_layouts; i++) {
		const DkLayout *layout = &state->layouts[i];
		char *label = dk_label(state, i);
		char *text = g_strdup_printf("%s%s", i == state->current ? "• " : "",
			*layout->name ? layout->name : label);
		char *escaped = g_markup_escape_text(text, -1);
		printf("  <item label=\"%s\"><action name=\"SetKeyboardLayout\" to=\"%u\"/></item>\n",
			escaped, i);
		g_free(escaped);
		g_free(text);
		g_free(label);
	}
	printf("</openbox_pipe_menu>\n");
}

/* A menu with one title in it, not an item: nothing to choose */
static void
print_menu_unavailable(void)
{
	printf("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<openbox_pipe_menu>\n"
		"  <separator label=\"Keyboard layouts are not available\"/>\n"
		"</openbox_pipe_menu>\n");
}

static int
usage(void)
{
	fprintf(stderr, "usage: dodo-keyboard get | set N | last | next | prev | menu\n");
	return 2;
}

/* Digits only, within 32 bits */
static gboolean
parse_index(const char *text, uint32_t *index)
{
	if (!*text || text[strspn(text, "0123456789")]) {
		return FALSE;
	}
	guint64 value = g_ascii_strtoull(text, NULL, 10);
	if (value > G_MAXUINT32) {
		return FALSE;
	}
	*index = (uint32_t)value;
	return TRUE;
}

static int
fail(GError *error)
{
	fprintf(stderr, "dodo-keyboard: %s\n", error->message);
	g_error_free(error);
	return 2;
}

int
main(int argc, char **argv)
{
	if (argc < 2) {
		return usage();
	}
	const char *cmd = argv[1];
	gboolean is_set = strcmp(cmd, "set") == 0;
	DkHow how = DK_HOW_LAST;
	uint32_t index = 0;
	if (is_set) {
		if (argc != 3 || !parse_index(argv[2], &index)) {
			return usage();
		}
	} else if (argc != 2) {
		return usage();
	} else if (strcmp(cmd, "last") == 0) {
		how = DK_HOW_LAST;
	} else if (strcmp(cmd, "next") == 0) {
		how = DK_HOW_NEXT;
	} else if (strcmp(cmd, "prev") == 0) {
		how = DK_HOW_PREV;
	} else if (strcmp(cmd, "get") != 0 && strcmp(cmd, "menu") != 0) {
		return usage();
	}

	gboolean is_menu = strcmp(cmd, "menu") == 0;
	GError *error = NULL;
	DkClient *client = dk_client_new(NULL, &error);
	if (!client) {
		if (is_menu) {
			print_menu_unavailable();
		}
		return fail(error);
	}
	int rc = 0;
	if (!dk_client_wait_ready(client, TIMEOUT_MS, &error)) {
		if (is_menu) {
			print_menu_unavailable();
		}
		rc = fail(error);
		goto out;
	}
	const DkState *state = dk_client_state(client);
	if (strcmp(cmd, "get") == 0) {
		for (guint i = 0; i < state->n_layouts; i++) {
			print_layout(state, i);
		}
		goto out;
	}
	if (is_menu) {
		print_menu(state);
		goto out;
	}

	uint32_t serial = state->serial;
	if (is_set) {
		if (index >= state->n_layouts) {
			fprintf(stderr, "dodo-keyboard: no layout %u: there are %u\n", index,
				state->n_layouts);
			rc = 1;
			goto out;
		}
		dk_client_set(client, state->serial, index);
	} else {
		dk_client_relative(client, how);
	}
	if (!dk_client_sync(client, TIMEOUT_MS, &error)) {
		rc = fail(error);
		goto out;
	}
	state = dk_client_state(client);
	if (!state) {
		fprintf(stderr, "dodo-keyboard: the connection to the compositor broke\n");
		rc = 2;
		goto out;
	}
	print_layout(state, state->current);
	if (!is_set) {
		goto out;
	}
	if (state->serial != serial) {
		/* Only that is known: the compositor may have switched in the old keymap first */
		fprintf(stderr, "dodo-keyboard: the keymap changed meanwhile: layout %u may name"
			" another layout now\n", index);
		rc = 1;
	} else if (state->current != index) {
		fprintf(stderr, "dodo-keyboard: the compositor did not switch to layout %u"
			" (is the session locked?)\n", index);
		rc = 1;
	}
out:
	dk_client_free(client);
	return rc;
}
