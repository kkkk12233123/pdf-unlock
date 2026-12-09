"""アプリアイコン (1024x1024) を描く。 python3 scripts/make_icon.py （Pillow が必要）"""

from pathlib import Path

from PIL import Image, ImageDraw

S = 4  # スーパーサンプリング倍率
N = 1024 * S
OUT = Path(__file__).resolve().parent.parent / "PDFUnlock" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"


def px(v: float) -> int:
    return int(v * S)


img = Image.new("RGB", (N, N))
top, bottom = (37, 99, 235), (30, 58, 138)
d = ImageDraw.Draw(img)
for y in range(N):
    t = y / (N - 1)
    d.line([(0, y), (N, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(top, bottom)))

# 書類
doc = [(px(250), px(170)), (px(640), px(170)), (px(790), px(320)), (px(790), px(860)), (px(250), px(860))]
d.polygon(doc, fill=(255, 255, 255))
d.polygon([(px(640), px(170)), (px(790), px(320)), (px(640), px(320))], fill=(203, 213, 225))
d.rounded_rectangle([px(320), px(250), px(560), px(300)], radius=px(12), fill=(220, 38, 38))  # "PDF" 帯
for i, y in enumerate((380, 440, 500)):
    d.rounded_rectangle([px(320), px(y), px(720 - i * 60), px(y + 26)], radius=px(13), fill=(203, 213, 225))

# 開いた南京錠
amber = (245, 158, 11)
d.rounded_rectangle([px(440), px(600), px(840), px(900)], radius=px(48), fill=amber)
shackle_box = [px(520), px(400), px(760), px(680)]
d.arc(shackle_box, start=180, end=360, fill=amber, width=px(52))
d.line([(px(546), px(538)), (px(546), px(570))], fill=amber, width=px(52))  # 左の脚は本体から外れて持ち上がった状態
d.line([(px(734), px(538)), (px(734), px(610))], fill=amber, width=px(52))
d.ellipse([px(610), px(700), px(670), px(760)], fill=(120, 53, 15))
d.rounded_rectangle([px(625), px(730), px(655), px(820)], radius=px(12), fill=(120, 53, 15))

img.resize((1024, 1024), Image.LANCZOS).save(OUT)
print("wrote", OUT)
