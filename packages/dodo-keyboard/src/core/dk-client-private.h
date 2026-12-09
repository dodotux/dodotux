// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
//
// For the tests only, not part of the core's interface: what the client's GLib source asks the
// main loop to poll the connection for now (0 when it has no source). Lets a test see the source
// wait for writing while the socket is full and go back to reading only once it has drained.
#pragma once
#include "dk-client.h"

GIOCondition dk_client_polls(DkClient *client);
