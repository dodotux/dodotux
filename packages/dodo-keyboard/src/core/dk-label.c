// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
#include "dk-label.h"
#include <string.h>

/* The label before numbering: from the code alone, or NULL without a code */
static char *
base_label(const DkLayout *layout)
{
	const char *code = layout->code;
	size_t len = strcspn(code, "(");
	if (len == 0) {
		return NULL;
	}
	if ((len == 2 && strncmp(code, "us", 2) == 0) || (len == 2 && strncmp(code, "gb", 2) == 0)) {
		return g_strdup("EN");
	}
	char *base = g_strndup(code, len);
	char *upper = g_ascii_strup(base, -1);
	g_free(base);
	return upper;
}

char *
dk_label(const DkState *state, guint index)
{
	g_return_val_if_fail(index < state->n_layouts, NULL);
	char *label = base_label(&state->layouts[index]);
	if (!label) {
		return g_strdup_printf("#%u", index + 1);
	}
	guint same = 0;
	for (guint i = 0; i < index; i++) {
		char *other = base_label(&state->layouts[i]);
		if (other && strcmp(other, label) == 0) {
			same++;
		}
		g_free(other);
	}
	if (same == 0) {
		return label;
	}
	char *numbered = g_strdup_printf("%s·%u", label, same + 1);
	g_free(label);
	return numbered;
}
