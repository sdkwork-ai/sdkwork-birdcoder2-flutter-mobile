#!/usr/bin/env python3
"""Draws the Mac icons from the canonical Birdcoder raster (app/assets/brand/app-icon.png).

  python3 tooling/desktop/make-macos-icons.py

The generator is app/tool/make_app_icons.py (it writes every platform's icons, the
Mac's AppIcon.appiconset and the menu bar's template image among them); this entry
point stays for the docs and scripts that call it. Needs Pillow.
"""
import pathlib
import runpy

ROOT = pathlib.Path(__file__).resolve().parents[2]

if __name__ == "__main__":
    runpy.run_path(str(ROOT / "app/tool/make_app_icons.py"), run_name="__main__")
