"""Puts the pictures of a folder that differ side by side in one JPEG, on the standard output."""
import io, pathlib, sys
from PIL import Image, ImageChops

kept = []
for path in sorted(pathlib.Path(sys.argv[1]).glob("*.png")):
    try:
        picture = Image.open(path).convert("RGB")
    except OSError:
        continue  # taken while the screen was off
    picture = picture.resize((270, picture.height * 270 // picture.width))
    if not kept or picture.size != kept[-1].size or ImageChops.difference(picture, kept[-1]).convert("L").histogram()[24:] != [0] * 232:
        kept.append(picture)
kept = kept[:: max(1, len(kept) // 16)][:20]
if kept:
    across, height = 10, max(p.height for p in kept)
    sheet = Image.new("RGB", (across * 276, (len(kept) + across - 1) // across * (height + 6)), "purple")
    for i, picture in enumerate(kept):
        sheet.paste(picture, (i % across * 276, i // across * (height + 6)))
    data = io.BytesIO()
    sheet.save(data, "JPEG", quality=55)
    sys.stdout.buffer.write(data.getvalue())
