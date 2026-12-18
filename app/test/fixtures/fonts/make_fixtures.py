"""產生測試用字型檔（只留英文字母數字，檔案很小）。

用法：python3 make_fixtures.py
來源字型都是 SIL OFL／自由授權：Liberation Sans Bold、DejaVu Sans Bold、URW C059 Bold。
檔案產生後直接放在這個資料夾，測試讀這些檔，不要手改。
"""

import shutil
from fontTools import subset
from fontTools.ttLib import TTFont, TTCollection

LIB = '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf'
DEJAVU = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
C059 = '/usr/share/fonts/opentype/urw-base35/C059-Bold.otf'
TEXT = ''.join(chr(c) for c in range(0x20, 0x7F))


def small(path):
    opts = subset.Options()
    opts.notdef_outline = True
    font = TTFont(path)
    s = subset.Subsetter(opts)
    s.populate(text=TEXT)
    s.subset(font)
    return font


small(LIB).save('t.ttf')
small(C059).save('t.otf')
f = small(LIB)
f.flavor = 'woff'
f.save('t.woff')
f = small(LIB)
f.flavor = 'woff2'
f.save('t.woff2')
c = TTCollection()
c.fonts = [small(LIB), small(DEJAVU)]
c.save('t.ttc')

# 壞檔
open('bad_text.ttf', 'wb').write(b'hello this is not a font' * 50)
open('bad_empty.ttf', 'wb').write(b'')
d = open('t.ttf', 'rb').read()
open('bad_trunc.ttf', 'wb').write(d[: len(d) // 3])


def width(font):
    cm = font.getBestCmap()
    h = font['hmtx']
    return sum(h[cm[ord(c)]][0] for c in 'Hello Wmi') * 100 / font['head'].unitsPerEm


print('t.ttf', width(TTFont('t.ttf')))
print('t.otf', width(TTFont('t.otf')))
for i, f in enumerate(TTCollection('t.ttc').fonts):
    print('t.ttc face', i, width(f))
