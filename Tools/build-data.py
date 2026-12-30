"""Fabrique les données hors ligne de Palette : icônes Lucide et emojis.

Usage : python3 -I Tools/build-data.py <lucide-static déballé> <emojibase-data déballé>
Les deux dossiers viennent de `npm pack lucide-static` et `npm pack emojibase-data`.
"""
import json
import re
import sys
from html import escape
from pathlib import Path

lucide, emojibase = Path(sys.argv[1]), Path(sys.argv[2])
out = Path(__file__).resolve().parent.parent / "Sources/PaletteKit/Resources"


def dump(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":")), "utf-8")
    print(name, len(value), "entrées")


def markup(nodes):
    return "".join(
        "<%s %s/>" % (tag, " ".join('%s="%s"' % (k, escape(str(v))) for k, v in attrs.items() if k != "key"))
        for tag, attrs in nodes
    )


tags = json.loads((lucide / "tags.json").read_text("utf-8"))
nodes = json.loads((lucide / "icon-nodes.json").read_text("utf-8"))


def shapes(svg):
    return re.sub(r"\s+", "", re.sub(r"<!--.*?-->|<svg.*?>|</svg>", "", svg, flags=re.S))


# Les anciens noms (« edit », « trash-2 ») n'existent plus que comme fichiers, au même dessin que le nouveau.
files = {path.stem: shapes(path.read_text("utf-8")) for path in (lucide / "icons").glob("*.svg")}
current = {files[name]: name for name in nodes}
aliases = {}
for name in sorted(files.keys() - nodes.keys()):
    if files[name] in current:
        aliases.setdefault(current[files[name]], []).append(name)
    else:
        print("ancien nom sans équivalent :", name)
dump("lucide.json", [
    {"n": name, "a": aliases.get(name, []), "t": tags.get(name, []), "s": markup(node)}
    for name, node in sorted(nodes.items())
])
(out / "lucide-LICENSE.txt").write_text((lucide / "LICENSE").read_text("utf-8"), "utf-8")

english = {e["hexcode"]: e for e in json.loads((emojibase / "en/data.json").read_text("utf-8"))}
emojis = []
for e in json.loads((emojibase / "fr/data.json").read_text("utf-8")):
    # Sans groupe : les lettres régionales seules. Groupe 2 : les teintes de peau et de cheveux.
    if e.get("group") is None or e["group"] == 2:
        continue
    en = english.get(e["hexcode"], {})
    words = e.get("tags", []) + en.get("tags", [])
    emojis.append((e["order"], {"e": e["emoji"], "l": e["label"], "a": [en["label"]] if en else [], "g": e["group"], "t": sorted(set(words))}))
dump("emoji.json", [entry for _, entry in sorted(emojis, key=lambda pair: pair[0])])
(out / "emojibase-LICENSE.txt").write_text((emojibase / "LICENSE").read_text("utf-8"), "utf-8")
