// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 The Dodotux authors
//
// For the tests, not part of the core's public interface (dk-client.h), though the core library
// carries it: what the client's GLib source last asked the main loop to poll the connection for
// (0 when it has no source). Lets a test see the source wait for writing while the socket is full
// and go back to reading only once it has drained.
#pragma once
#include "dk-client.h"

GIOCondition dk_client_polls(DkClient *client);
