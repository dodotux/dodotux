#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# blur-wallpaper.py <wallpaper.png> <out.jpg>: the background of the Dodo lock screen, the wallpaper
# slightly blurred (a Gaussian blur of radius 6 at the wallpaper's own size), made at package build
# time so the repository keeps one source picture. Run by debian/rules.
import sys

from PIL import Image, ImageFilter

src, out = sys.argv[1:3]
with Image.open(src) as im:
    im.convert("RGB").filter(ImageFilter.GaussianBlur(6)).save(out, "JPEG", quality=90)
