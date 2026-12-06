// The defaults of Dodotux Nest for Firefox ESR, read by Debian's Firefox from /etc/firefox-esr.
// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodobian authors
//
// Compact density: the toolbars and tabs as low as the 32 px title bars of the rest of the
// desktop. Defaults, not locked: a choice made in Customize Toolbar wins. Mozilla calls compact
// "not supported" since Firefox 89; the package test checks every new ESR still applies it.
pref("browser.uidensity", 1);
pref("browser.compactmode.show", true);
