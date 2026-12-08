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
 *   dodo-keyboard menu         a labwc pipe menu of the layouts
 *
 * A switch prints the line of the layout in use after it, as the compositor tells it.
 * Exit status: 0 done; 1 refused (no layout N, or the compositor did not switch: the session
 * may be locked); 2 could not do it (no compositor, no protocol, a broken connection, no
 * answer in time, wrong arguments).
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

/* The layout a relative switch leads to, or the current one when it changes nothing */
static uint32_t
relative_target(const DkState *state, DkHow how)
{
	guint n = state->n_layouts;
	switch (how) {
	case DK_HOW_LAST:
		return state->previous;
	case DK_HOW_NEXT:
		return (state->current + 1) % n;
	case DK_HOW_PREV:
		return (state->current + n - 1) % n;
	}
	return state->current;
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

	GError *error = NULL;
	DkClient *client = dk_client_new(NULL, &error);
	if (!client) {
		return fail(error);
	}
	int rc = 0;
	if (!dk_client_wait_ready(client, TIMEOUT_MS, &error)) {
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
	if (strcmp(cmd, "menu") == 0) {
		print_menu(state);
		goto out;
	}

	uint32_t target;
	uint32_t serial = state->serial;
	if (is_set) {
		if (index >= state->n_layouts) {
			fprintf(stderr, "dodo-keyboard: no layout %u: there are %u\n", index,
				state->n_layouts);
			rc = 1;
			goto out;
		}
		target = index;
		dk_client_set(client, state->serial, index);
	} else {
		target = relative_target(state, how);
		if (target != state->current) {
			dk_client_relative(client, how);
		}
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
	/* A relative switch carries no serial: the compositor made it in the new keymap */
	if (is_set && state->serial != serial) {
		fprintf(stderr, "dodo-keyboard: the keymap changed meanwhile: layout %u is another"
			" layout now, nothing was switched to it\n", target);
		rc = 1;
	} else if (state->current != target) {
		fprintf(stderr, "dodo-keyboard: the compositor did not switch to layout %u"
			" (is the session locked?)\n", target);
		rc = 1;
	}
out:
	dk_client_free(client);
	return rc;
}
