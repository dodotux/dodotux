// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
#include "dk-label.h"

/* The labels of a list given as "code:variant" items, joined by spaces */
static char *
labels(const char *const *items)
{
	DkState state = { 0 };
	state.n_layouts = g_strv_length((char **)items);
	state.layouts = g_new0(DkLayout, state.n_layouts);
	for (guint i = 0; i < state.n_layouts; i++) {
		char **parts = g_strsplit(items[i], ":", 2);
		state.layouts[i].code = g_strdup(parts[0] ? parts[0] : "");
		state.layouts[i].variant = g_strdup(parts[0] && parts[1] ? parts[1] : "");
		state.layouts[i].name = g_strdup("");
		g_strfreev(parts);
	}
	GString *out = g_string_new(NULL);
	for (guint i = 0; i < state.n_layouts; i++) {
		char *label = dk_label(&state, i);
		g_string_append_printf(out, "%s%s", i ? " " : "", label);
		g_free(label);
	}
	for (guint i = 0; i < state.n_layouts; i++) {
		g_free(state.layouts[i].code);
		g_free(state.layouts[i].variant);
		g_free(state.layouts[i].name);
	}
	g_free(state.layouts);
	return g_string_free(out, FALSE);
}

#define CHECK(expected, ...) do { \
	const char *items[] = { __VA_ARGS__, NULL }; \
	char *got = labels(items); \
	g_assert_cmpstr(got, ==, expected); \
	g_free(got); \
} while (0)

static void
test_codes(void)
{
	CHECK("EN RU UA", "us", "ru", "ua");
}

static void
test_gb_is_english(void)
{
	CHECK("EN DE", "gb", "de");
}

static void
test_same_label_numbered(void)
{
	CHECK("EN EN·2 RU", "us", "us:intl", "ru");
}

static void
test_variant_in_the_code(void)
{
	CHECK("DE DE·2", "de", "de(neo)");
}

static void
test_no_code(void)
{
	CHECK("#1 #2", "", "");
}

int
main(int argc, char **argv)
{
	g_test_init(&argc, &argv, NULL);
	g_test_add_func("/label/codes", test_codes);
	g_test_add_func("/label/gb-is-english", test_gb_is_english);
	g_test_add_func("/label/same-label-numbered", test_same_label_numbered);
	g_test_add_func("/label/variant-in-the-code", test_variant_in_the_code);
	g_test_add_func("/label/no-code", test_no_code);
	return g_test_run();
}
