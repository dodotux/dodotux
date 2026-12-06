# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodobian authors
#
# firefox-density.py : ask a Firefox started with --marionette (it listens on localhost:2828) for the
# density its browser window shows and the two preferences behind it, and print them as
# "uidensity=<attribute> browser.uidensity=<n> browser.compactmode.show=<bool>". The attribute is
# what Firefox applied, so it says whether this release still honours compact density.
# Used by packages/dodotux-nest/test.sh.
import json
import socket
import sys
import time

port = 2828
sock = None
for _ in range(120):
    try:
        sock = socket.create_connection(("127.0.0.1", port), timeout=30)
        break
    except OSError:
        time.sleep(0.5)
if sock is None:
    raise SystemExit("no Marionette server")
buf = b""


def receive():
    data = sock.recv(65536)
    if not data:
        raise SystemExit("Marionette closed the connection")
    return data


def read():
    global buf
    while b":" not in buf:
        buf += receive()
    head, rest = buf.split(b":", 1)
    size = int(head)
    while len(rest) < size:
        rest += receive()
    buf = rest[size:]
    return json.loads(rest[:size])


msg_id = 0


def command(name, params):
    global msg_id
    msg_id += 1
    data = json.dumps([0, msg_id, name, params]).encode()
    sock.sendall(str(len(data)).encode() + b":" + data)
    reply = read()
    if reply[2] is not None:
        raise SystemExit(f"{name}: {reply[2]}")
    return reply[3]


read()  # the server's greeting
command("WebDriver:NewSession", {"capabilities": {}})
command("Marionette:SetContext", {"value": "chrome"})
value = command("WebDriver:ExecuteScript", {"script": """
    const win = Services.wm.getMostRecentWindow("navigator:browser");
    return [win ? win.document.documentElement.getAttribute("uidensity") : "no-window",
            Services.prefs.getIntPref("browser.uidensity", -1),
            Services.prefs.getBoolPref("browser.compactmode.show", false)];
""", "args": []})["value"]
print(f"uidensity={value[0]} browser.uidensity={value[1]} browser.compactmode.show={str(value[2]).lower()}")
# Firefox may close the connection as it quits, before or after its answer
try:
    command("Marionette:Quit", {"flags": ["eForceQuit"]})
except (SystemExit, OSError):
    pass
