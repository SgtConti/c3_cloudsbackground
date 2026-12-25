#!/usr/bin/env python3
"""Checks that this version can take the place of 1.3.0.0 in a finished project.

    python3 tools/check_compat.py

Construct projects refer to an effect by its id, and events, timelines and saved games
refer to its parameters by position. So the id, the renderer flags and the 17 parameters
of 1.3 have to stay as they were, in that order; new ones go behind them.

A new parameter must not be a colour. A saved game holds the values of the version it was
saved with, and Construct puts them back as they are: the new ones are missing. On WebGL a
missing number arrives in the shader as NaN, but a missing colour stops the game.
"""
import json
import sys
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
new = json.loads((root / "addon.json").read_text())
with zipfile.ZipFile(root / "dist" / "sgtconti_clouds_background-1.3.0.0.c3addon") as z:
    old = json.loads(z.read("addon.json"))

wrong = []
for key in ("id", "type", "supported-renderers", "blends-background", "must-predraw",
            "animated", "preserves-opaqueness"):
    if new.get(key) != old.get(key):
        wrong.append(f"{key} was {old.get(key)}, is {new.get(key)}")
count = len(old["parameters"])
for i, was in enumerate(old["parameters"]):
    now = new["parameters"][i] if i < len(new["parameters"]) else None
    if now != was:
        wrong.append(f"parameter {i} ({was['id']}) has changed")
for i, p in enumerate(new["parameters"][count:], count):
    if p["type"] == "color":
        wrong.append(f"parameter {i} ({p['id']}) is a colour: 1.3 saves would stop the game")
stored = next((p for p in new["parameters"][count:] if p["id"] == "stored"), None)
if not stored or stored["initial-value"] != 0:
    wrong.append("stored noise has to be off unless a project asks for it")

print("\n".join(wrong) if wrong else f"ok: the {count} parameters of 1.3.0.0 are unchanged")
sys.exit(bool(wrong))
