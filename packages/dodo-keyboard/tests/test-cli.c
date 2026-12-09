// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
/*
 * The command against the fake compositor: the command runs as a child, this process serves it
 * until it exits. argv[1] is the command.
 */
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include "fake-server.h"

static const char *cli;
static const char *const three[] = { "us::English (US)", "ru::Russian", "ua::Ukrainian", NULL };

typedef struct {
	int status;
	char *out;
	char *err;
} Run;

static char *
read_all(int fd)
{
	GString *text = g_string_new(NULL);
	char buf[4096];
	ssize_t n;
	while ((n = read(fd, buf, sizeof(buf))) > 0) {
		g_string_append_len(text, buf, n);
	}
	close(fd);
	return g_string_free(text, FALSE);
}

/* Runs the command with args against server (NULL: a display that does not exist) */
static Run
run(FakeServer *server, const char *const *args)
{
	GPtrArray *argv = g_ptr_array_new();
	g_ptr_array_add(argv, (char *)cli);
	for (; *args; args++) {
		g_ptr_array_add(argv, (char *)*args);
	}
	g_ptr_array_add(argv, NULL);
	char **env = g_get_environ();
	env = g_environ_setenv(env, "WAYLAND_DISPLAY",
		server ? fake_server_socket(server) : "no-such-wayland-display", TRUE);
	GPid pid;
	int out, err;
	GError *error = NULL;
	g_assert_true(g_spawn_async_with_pipes(NULL, (char **)argv->pdata, env,
		G_SPAWN_DO_NOT_REAP_CHILD, NULL, NULL, &pid, NULL, &out, &err, &error));
	g_assert_no_error(error);
	Run r = { 0 };
	gint64 deadline = g_get_monotonic_time() + 10 * G_USEC_PER_SEC;
	while (waitpid(pid, &r.status, WNOHANG) == 0) {
		g_assert_cmpint(g_get_monotonic_time(), <, deadline);
		if (server) {
			fake_server_pump(server, 5);
		} else {
			g_usleep(5000);
		}
	}
	g_assert_true(WIFEXITED(r.status));
	r.status = WEXITSTATUS(r.status);
	r.out = read_all(out);
	r.err = read_all(err);
	g_spawn_close_pid(pid);
	g_strfreev(env);
	g_ptr_array_unref(argv);
	return r;
}

static void
run_clear(Run *r)
{
	g_free(r->out);
	g_free(r->err);
}

#define RUN(server, ...) run(server, (const char *const[]){ __VA_ARGS__, NULL })

/* K10: get, one line per layout */
static void
test_get(void)
{
	const char *const layouts[] = { "us::English (US)", "us:intl:English (US, intl.)", NULL };
	FakeServer *server = fake_server_new(TRUE, layouts);
	Run r = RUN(server, "get");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==,
		"0\tcurrent\tEN\tus\t\tEnglish (US)\n"
		"1\t-\tEN·2\tus\tintl\tEnglish (US, intl.)\n");
	run_clear(&r);
	fake_server_free(server);
}

/* K11: set, last, next, prev: the line of the layout in use after each */
static void
test_switches(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	Run r = RUN(server, "set", "1");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "1\tcurrent\tRU\tru\t\tRussian\n");
	run_clear(&r);
	r = RUN(server, "last");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "0\tcurrent\tEN\tus\t\tEnglish (US)\n");
	run_clear(&r);
	r = RUN(server, "prev");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "2\tcurrent\tUA\tua\t\tUkrainian\n");
	run_clear(&r);
	r = RUN(server, "next");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "0\tcurrent\tEN\tus\t\tEnglish (US)\n");
	run_clear(&r);
	r = RUN(server, "get");
	g_assert_cmpstr(r.out, ==,
		"0\tcurrent\tEN\tus\t\tEnglish (US)\n"
		"1\t-\tRU\tru\t\tRussian\n"
		"2\tprevious\tUA\tua\t\tUkrainian\n");
	run_clear(&r);
	fake_server_free(server);
}

/* last with nothing to go back to: sent, nothing switches, done */
static void
test_last_without_history(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	Run r = RUN(server, "last");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "0\tcurrent\tEN\tus\t\tEnglish (US)\n");
	g_assert_cmpstr(r.err, ==, "");
	g_assert_cmpuint(fake_server_n_relative(server), ==, 1);
	run_clear(&r);
	fake_server_free(server);
}

/* A relative switch the compositor ignores (a locked session): done, the layout in use printed */
static void
test_relative_locked(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	fake_server_set_locked(server, TRUE);
	Run r = RUN(server, "next");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "0\tcurrent\tEN\tus\t\tEnglish (US)\n");
	g_assert_cmpstr(r.err, ==, "");
	g_assert_cmpuint(fake_server_n_relative(server), ==, 1);
	run_clear(&r);
	fake_server_free(server);
}

/* K7: no such layout: refused here, nothing sent */
static void
test_no_such_layout(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	Run r = RUN(server, "set", "3");
	g_assert_cmpint(r.status, ==, 1);
	g_assert_nonnull(strstr(r.err, "no layout 3"));
	g_assert_cmpuint(fake_server_n_set(server), ==, 0);
	run_clear(&r);
	fake_server_free(server);
}

/* The compositor did not switch (a locked session): refused, said so */
static void
test_locked(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	fake_server_set_locked(server, TRUE);
	Run r = RUN(server, "set", "2");
	g_assert_cmpint(r.status, ==, 1);
	g_assert_cmpstr(r.out, ==, "0\tcurrent\tEN\tus\t\tEnglish (US)\n");
	g_assert_nonnull(strstr(r.err, "did not switch to layout 2"));
	g_assert_cmpuint(fake_server_n_set(server), ==, 1);
	run_clear(&r);
	fake_server_free(server);
}

/* K12: a new keymap while switching: N may name another layout now, said so, not done */
static void
test_keymap_changed(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	fake_server_set_renew_on_set(server, TRUE);
	Run r = RUN(server, "set", "0");
	g_assert_cmpint(r.status, ==, 1);
	g_assert_nonnull(strstr(r.err, "the keymap changed"));
	run_clear(&r);
	fake_server_free(server);
}

/*
 * A relative switch has no serial: made in the new keymap, it is done. From layout 1, next in
 * the old keymap would be 2; the new keymap starts on 0, so next leads to 1.
 */
static void
test_keymap_changed_relative(void)
{
	FakeServer *server = fake_server_new(TRUE, three);
	fake_server_switch(server, 1);
	fake_server_set_renew_on_set(server, TRUE);
	Run r = RUN(server, "next");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==, "1\tcurrent\tRU\tru\t\tRussian\n");
	g_assert_cmpstr(r.err, ==, "");
	run_clear(&r);
	fake_server_free(server);
}

/* K9b: the pipe menu when the layouts cannot be read: a menu saying so, could not do it */
#define MENU_UNAVAILABLE \
	"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<openbox_pipe_menu>\n" \
	"  <separator label=\"Keyboard layouts are not available\"/>\n" \
	"</openbox_pipe_menu>\n"
static void
test_menu_could_not(void)
{
	FakeServer *server = fake_server_new(FALSE, three);
	Run r = RUN(server, "menu");
	g_assert_cmpint(r.status, ==, 2);
	g_assert_cmpstr(r.out, ==, MENU_UNAVAILABLE);
	g_assert_nonnull(strstr(r.err, "does not offer dodo_keyboard_layout_manager_v1"));
	run_clear(&r);
	fake_server_free(server);
	r = RUN(NULL, "menu");
	g_assert_cmpint(r.status, ==, 2);
	g_assert_cmpstr(r.out, ==, MENU_UNAVAILABLE);
	g_assert_nonnull(strstr(r.err, "no Wayland compositor"));
	run_clear(&r);
	const char *const extra[] = { "menu", "1", NULL };
	r = run(NULL, extra);
	g_assert_cmpint(r.status, ==, 2);
	g_assert_cmpstr(r.out, ==, "");
	g_assert_nonnull(strstr(r.err, "usage:"));
	run_clear(&r);
}

/* K5: no protocol, no compositor, bad arguments: could not do it */
static void
test_could_not(void)
{
	FakeServer *server = fake_server_new(FALSE, three);
	Run r = RUN(server, "get");
	g_assert_cmpint(r.status, ==, 2);
	g_assert_nonnull(strstr(r.err, "does not offer dodo_keyboard_layout_manager_v1"));
	g_assert_cmpstr(r.out, ==, "");
	run_clear(&r);
	fake_server_free(server);
	r = RUN(NULL, "get");
	g_assert_cmpint(r.status, ==, 2);
	g_assert_nonnull(strstr(r.err, "no Wayland compositor"));
	run_clear(&r);
	const char *const bad[][3] = {
		{ "set", NULL }, { "set", "x" }, { "set", "4294967296" }, { "jump", NULL },
		{ "get", "1" },
	};
	for (guint i = 0; i < G_N_ELEMENTS(bad); i++) {
		r = run(NULL, bad[i]);
		g_assert_cmpint(r.status, ==, 2);
		g_assert_nonnull(strstr(r.err, "usage:"));
		run_clear(&r);
	}
}

/* K9: the pipe menu: every layout, the current one marked, names escaped for XML */
static void
test_menu(void)
{
	const char *const layouts[] = { "us::English (US)", "xx::A<&\"'>", "ru::", NULL };
	FakeServer *server = fake_server_new(TRUE, layouts);
	Run r = RUN(server, "menu");
	g_assert_cmpint(r.status, ==, 0);
	g_assert_cmpstr(r.out, ==,
		"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<openbox_pipe_menu>\n"
		"  <item label=\"• English (US)\"><action name=\"SetKeyboardLayout\" to=\"0\"/></item>\n"
		"  <item label=\"A&lt;&amp;&quot;&apos;&gt;\"><action name=\"SetKeyboardLayout\" to=\"1\"/></item>\n"
		"  <item label=\"RU\"><action name=\"SetKeyboardLayout\" to=\"2\"/></item>\n"
		"</openbox_pipe_menu>\n");
	run_clear(&r);
	fake_server_free(server);
}

int
main(int argc, char **argv)
{
	g_test_init(&argc, &argv, NULL);
	g_assert_cmpint(argc, ==, 2);
	cli = argv[1];
	char *runtime = g_dir_make_tmp("dk-test-XXXXXX", NULL);
	g_setenv("XDG_RUNTIME_DIR", runtime, TRUE);
	g_test_add_func("/cli/get", test_get);
	g_test_add_func("/cli/switches", test_switches);
	g_test_add_func("/cli/last-without-history", test_last_without_history);
	g_test_add_func("/cli/no-such-layout", test_no_such_layout);
	g_test_add_func("/cli/locked", test_locked);
	g_test_add_func("/cli/relative-locked", test_relative_locked);
	g_test_add_func("/cli/keymap-changed", test_keymap_changed);
	g_test_add_func("/cli/keymap-changed-relative", test_keymap_changed_relative);
	g_test_add_func("/cli/could-not", test_could_not);
	g_test_add_func("/cli/menu", test_menu);
	g_test_add_func("/cli/menu-could-not", test_menu_could_not);
	int rc = g_test_run();
	rmdir(runtime);
	g_free(runtime);
	return rc;
}
