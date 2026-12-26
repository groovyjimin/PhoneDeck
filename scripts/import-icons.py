#!/usr/bin/env python3
"""Turns data/icons.json of the npm package @icons-d2/mcp (0.1.1) into Resources/icons.json.
Usage: python3 -I scripts/import-icons.py <unpacked package folder> <Resources folder>"""
import json, re, shutil, sys

source, out = sys.argv[1], sys.argv[2]
ALLOWED = {"path", "g", "circle", "use", "defs", "ellipse", "rect", "clipPath", "mask"}
sets = []
for s in json.load(open(source + "/data/icons.json"))["sets"]:
    # Line Dual only differs from Linear in a second colour, and buttons draw in one.
    styles = [x["id"] for x in s["styles"] if x["id"] != "line-dual"]
    icons = []
    for _, shape, style, category, aliases, body in s["icons"]:
        if style not in styles:
            continue
        tags = set(re.findall(r"<([A-Za-z]+)", body))
        refs = re.findall(r'(?:href=")(.)|url\((.)', body)
        if not tags <= ALLOWED or any((a or b) != "#" for a, b in refs) or re.search(r"\son\w+=", body):
            sys.exit(f"unexpected content in {s['id']} {shape}")
        icons.append([shape, style, category, aliases, body])
    sets.append({"id": s["id"], "multicolor": s["multicolor"], "styles": styles, "icons": icons})
    print(s["id"], len(icons))
json.dump({"sets": sets}, open(out + "/icons.json", "w"), ensure_ascii=False, separators=(",", ":"))
shutil.copy(source + "/LICENSE-ICONS.md", out + "/LICENSE-ICONS.md")
