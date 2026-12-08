/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright (C) 2026 The Dodotux authors */
#ifndef DK_LABEL_H
#define DK_LABEL_H

#include "dk-client.h"

G_BEGIN_DECLS

/*
 * The short label of layout index of state, for a key on a panel: "EN" for the codes us and gb,
 * else the code (without a variant in parentheses) in capitals; a label already given to a layout
 * before it in the list gets "·2", "·3"; "#N" (from 1) for a layout without a code. A label is
 * for this list only: it is never kept.
 */
char *dk_label(const DkState *state, guint index);

G_END_DECLS

#endif /* DK_LABEL_H */
