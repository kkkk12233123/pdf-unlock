"""テスト用の暗号化 PDF を作る。

使い方:
    python3 -m venv .venv && .venv/bin/pip install pikepdf reportlab
    .venv/bin/python scripts/make_fixtures.py

出力先: PDFUnlockTests/Fixtures/
qpdf（pikepdf 経由）で暗号化するので、Apple 以外のツールで作られた PDF でも
解除できるかをテストで確認できる。
"""

from pathlib import Path
import tempfile

import pikepdf
from pikepdf import Encryption, Permissions
from reportlab.lib.pagesizes import A4
from reportlab.pdfgen import canvas

OUT = Path(__file__).resolve().parent.parent / "PDFUnlockTests" / "Fixtures"
MARKER = "PDFUNLOCK-MARKER"
USER_PW = "user-pass"
OWNER_PW = "owner-pass"
JAPANESE_PW = "日本語パスワード"

NO_PERMISSIONS = Permissions(
    accessibility=False,
    extract=False,
    modify_annotation=False,
    modify_assembly=False,
    modify_form=False,
    modify_other=False,
    print_lowres=False,
    print_highres=False,
)


def base_pdf(path: Path, pages: int = 2, annotated: bool = False) -> None:
    c = canvas.Canvas(str(path), pagesize=A4, invariant=1)
    for i in range(pages):
        c.setFont("Helvetica", 24)
        c.drawString(72, 750, f"{MARKER} page {i + 1}")
        if annotated:
            key = f"page{i + 1}"
            c.bookmarkPage(key)
            c.addOutlineEntry(f"Chapter {i + 1}", key, level=0)
            c.linkURL("https://example.com/", (72, 700, 300, 730), relative=0)
            c.drawString(72, 705, "link")
        c.showPage()
    c.save()


def encrypt(src: Path, dst: Path, enc: Encryption | None, rotate: int = 0) -> None:
    with pikepdf.open(src) as pdf:
        if rotate:
            for page in pdf.pages:
                page.obj.Rotate = rotate
        pdf.save(dst, encryption=enc if enc is not None else False)
    print("wrote", dst.relative_to(OUT.parent.parent))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        plain = Path(tmp) / "plain.pdf"
        annotated = Path(tmp) / "annotated.pdf"
        base_pdf(plain)
        base_pdf(annotated, annotated=True)

        # 暗号化なし
        encrypt(plain, OUT / "plain.pdf", None)

        # 閲覧パスワード付き（開くのにパスワードが必要）
        encrypt(plain, OUT / "open_aes256.pdf", Encryption(user=USER_PW, owner=OWNER_PW, R=6))
        encrypt(plain, OUT / "open_aes128.pdf", Encryption(user=USER_PW, owner=OWNER_PW, R=4, aes=True))
        encrypt(plain, OUT / "open_rc4_128.pdf", Encryption(user=USER_PW, owner=OWNER_PW, R=3, aes=False, metadata=False))
        encrypt(plain, OUT / "open_aes256_japanese.pdf", Encryption(user=JAPANESE_PW, owner=OWNER_PW, R=6))
        encrypt(annotated, OUT / "open_aes256_annotated.pdf", Encryption(user=USER_PW, owner=OWNER_PW, R=6))

        # 権限パスワードのみ（開けるが印刷・コピー・編集が禁止）
        encrypt(plain, OUT / "restricted_aes256.pdf",
                Encryption(user="", owner=OWNER_PW, R=6, allow=NO_PERMISSIONS))
        encrypt(plain, OUT / "restricted_rc4_40.pdf",
                Encryption(user="", owner=OWNER_PW, R=2, aes=False, allow=NO_PERMISSIONS, metadata=False))
        encrypt(plain, OUT / "restricted_rotated.pdf",
                Encryption(user="", owner=OWNER_PW, R=6, allow=NO_PERMISSIONS), rotate=90)


if __name__ == "__main__":
    main()
