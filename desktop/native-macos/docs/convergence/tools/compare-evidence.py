"""Build screenshot and frame comparisons from an explicit audit manifest."""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("manifest", type=Path, help="JSON with captures and each audit ID")
parser.add_argument("destination", type=Path)
args = parser.parse_args()
base = args.manifest.resolve().parent
manifest = json.loads(args.manifest.read_text())
args.destination.mkdir(parents=True, exist_ok=True)
font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 19)


def pairs(name, rows):
    sheet = Image.new("RGB", (1204, 412 * len(rows)), "#101827")
    draw = ImageDraw.Draw(sheet)
    for index, row in enumerate(rows):
        top = index * 412 + 8
        draw.text((12, top), f"{row['label']}  |  {' / '.join(row['ids'])}", font=font, fill="white")
        for client, key, x in (("Web", "web", 12), ("Native", "native", 606)):
            file = base / row[key]
            with Image.open(file) as sample:
                sample = sample.convert("RGB")
                sample.thumbnail((586, 370), Image.Resampling.LANCZOS)
                sheet.paste(sample, (x, top + 44))
            draw.text((x, top + 23), f"{client} {row.get(key + '_time', '')}", font=font, fill="#afd4ff")
    sheet.save(args.destination / name, quality=88)


for group in manifest:
    pairs(group["output"], group["pairs"])
(args.destination / "evidence-index.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
