// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
//
// Test helper, loaded into xfce4-panel with LD_PRELOAD by test.sh: counts the menus the panel
// creates with gtk_menu_new() and how many of them are still alive (not disposed), and writes
// "<created> <alive>" to the file named by MENUCOUNT_FILE on every change.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <gtk/gtk.h>

static int created, alive;

static void write_counts(void) {
    const char *path = g_getenv("MENUCOUNT_FILE");
    if (path == NULL) {
        return;
    }
    FILE *f = fopen(path, "w");
    if (f != NULL) {
        fprintf(f, "%d %d\n", created, alive);
        fclose(f);
    }
}

static void menu_gone(gpointer data, GObject *menu) {
    (void)data;
    (void)menu;
    alive--;
    write_counts();
}

GtkWidget *gtk_menu_new(void) {
    static GtkWidget *(*real)(void);
    if (real == NULL) {
        real = (GtkWidget * (*)(void)) dlsym(RTLD_NEXT, "gtk_menu_new");
    }
    GtkWidget *menu = real();
    created++;
    alive++;
    g_object_weak_ref(G_OBJECT(menu), menu_gone, NULL);
    write_counts();
    return menu;
}
