/* SPDX-License-Identifier: GPL-2.0-or-later
 * Copyright (C) 2026 The Dodotux authors
 *
 * For test.sh: starts PROGRAM INFO through xfce_spawn in the ways Python cannot reach (the
 * introspection data gives xfce_spawn's argv as one string): the caller's spawn flags, an
 * environment of its own and a working directory. Prints one JSON line as scope-spawn.py does.
 *   CHILD    "true" or "false" (child_process)
 *   FLAGS    sum of 1 G_SPAWN_CHILD_INHERITS_STDIN, 2 ..._STDOUT, 4 ..._STDERR,
 *            8 G_SPAWN_SEARCH_PATH_FROM_ENVP; G_SPAWN_SEARCH_PATH is always given
 *   ENV      "same" (envp NULL), "path" (ours with PATH=/usr/bin:/bin),
 *            "no-runtime-dir" (ours without XDG_RUNTIME_DIR)
 *   WORKDIR  a directory, or "-" for none
 * Usage: spawn-c CHILD FLAGS ENV WORKDIR PROGRAM INFO */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <gtk/gtk.h>
#include <libxfce4ui/libxfce4ui.h>

static gboolean quit (gpointer loop) { g_main_loop_quit (loop); return G_SOURCE_REMOVE; }

int
main (int argc, char **argv)
{
  static const GSpawnFlags bits[] = { G_SPAWN_CHILD_INHERITS_STDIN, G_SPAWN_CHILD_INHERITS_STDOUT,
                                      G_SPAWN_CHILD_INHERITS_STDERR, G_SPAWN_SEARCH_PATH_FROM_ENVP };
  GSpawnFlags flags = G_SPAWN_SEARCH_PATH;
  gchar **envp = NULL;
  gchar *child[3];
  GError *error = NULL;
  GMainLoop *loop;
  gboolean ok;
  long mask;

  if (argc != 7)
    {
      fprintf (stderr, "usage: spawn-c CHILD FLAGS ENV WORKDIR PROGRAM INFO\n");
      return 2;
    }
  /* copied before gtk_init, which takes its own options out of argv */
  gboolean as_child = strcmp (argv[1], "true") == 0;
  const gchar *workdir = strcmp (argv[4], "-") == 0 ? NULL : argv[4];
  const gchar *info = argv[6];

  mask = strtol (argv[2], NULL, 10);
  for (guint i = 0; i < G_N_ELEMENTS (bits); i++)
    if (mask & (1L << i))
      flags |= bits[i];
  if (strcmp (argv[3], "path") == 0)
    envp = g_environ_setenv (g_get_environ (), "PATH", "/usr/bin:/bin", TRUE);
  else if (strcmp (argv[3], "no-runtime-dir") == 0)
    envp = g_environ_unsetenv (g_get_environ (), "XDG_RUNTIME_DIR");
  child[0] = argv[5];
  child[1] = argv[6];
  child[2] = NULL;

  gtk_init (&argc, &argv);
  ok = xfce_spawn (NULL, workdir, child, envp, flags, FALSE, 0, NULL, as_child, &error);
  if (!ok)
    fprintf (stderr, "spawn failed: %s\n", error != NULL ? error->message : "(no error)");
  loop = g_main_loop_new (NULL, FALSE);
  g_timeout_add (3000, quit, loop);
  g_main_loop_run (loop);
  printf ("{\"ok\": %s, \"me\": %d, \"started\": %s, \"state\": \"n/a\"}\n", ok ? "true" : "false",
          (int) getpid (), g_file_test (info, G_FILE_TEST_EXISTS) ? "true" : "false");
  g_strfreev (envp);
  return 0;
}
