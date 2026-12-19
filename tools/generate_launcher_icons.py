"""Generate the game's launcher artwork. Requires Pillow."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
S = 1024
image = Image.new('RGB', (S, S), '#173b38')
draw = ImageDraw.Draw(image)
draw.rounded_rectangle((36, 36, 988, 988), radius=190, fill='#24534b')
draw.polygon([(105, 590), (512, 365), (919, 590), (512, 825)], fill='#61945d')
draw.polygon([(105, 590), (512, 825), (919, 590), (919, 625),
              (512, 862), (105, 625)], fill='#365e46')
draw.polygon([(242, 650), (279, 670), (715, 430), (676, 408)], fill='#c7b99b')
draw.polygon([(310, 478), (350, 456), (760, 687), (720, 710)], fill='#c7b99b')
draw.polygon([(345, 484), (512, 577), (512, 723), (345, 630)], fill='#edc985')
draw.polygon([(512, 577), (679, 484), (679, 630), (512, 723)], fill='#b78048')
draw.polygon([(321, 485), (512, 379), (703, 485), (512, 594)], fill='#edac3d')
draw.polygon([(321, 485), (512, 379), (512, 487), (512, 594)], fill='#f7c75b')
draw.polygon([(512, 379), (703, 485), (512, 594), (512, 487)], fill='#ce8031')
draw.polygon([(419, 601), (453, 620), (453, 661), (419, 643)], fill='#294d46')
draw.polygon([(563, 628), (602, 607), (602, 651), (563, 673)], fill='#294d46')
draw.ellipse((202, 455, 254, 515), fill='#82b96a')
draw.rectangle((224, 507, 232, 538), fill='#805936')
for folder, size in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96),
                     ('xxhdpi', 144), ('xxxhdpi', 192)]:
    image.resize((size, size), Image.Resampling.LANCZOS).save(
        ROOT / 'android/app/src/main/res' / f'mipmap-{folder}' / 'ic_launcher.png')
for name, size in [('Icon-192.png', 192), ('Icon-512.png', 512),
                   ('Icon-maskable-192.png', 192), ('Icon-maskable-512.png', 512)]:
    image.resize((size, size), Image.Resampling.LANCZOS).save(ROOT / 'web/icons' / name)
image.resize((32, 32), Image.Resampling.LANCZOS).save(ROOT / 'web/favicon.png')
