#!/usr/bin/env python3
"""
同梱の日本語フォント（Noto Sans JP）をサブセット化して容量を減らすツール。

残す文字:
  - ASCII 可視文字、全角英数・半角カナ
  - JIS X 0208（ひらがな・カタカナ・記号・第1/第2水準漢字 約6,000字）
  - lib/ 配下の .dart ファイルに書かれている全文字（↔ など JIS 外の記号も確実に残す）

使い方（fonttools が必要: pip install fonttools）:
    python tool/subset_fonts.py <元のフォントのフォルダ>

<元のフォントのフォルダ> には、サブセット化前の NotoSansJP-Regular.ttf /
NotoSansJP-Bold.ttf（Google Fonts のバリアブルフォントから wght=400/700 で
静的化したもの）を置く。サブセット済みのフォントを入力にすると、JIS 外の文字を
後から追加できないため必ず元のフォントから作り直すこと。
出力先は assets/fonts/。
"""

import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
WEIGHTS = ["Regular", "Bold"]


def collect_chars():
    chars = set(chr(c) for c in range(0x20, 0x7F))
    for hi in range(0xA1, 0xFF):
        for lo in range(0xA1, 0xFF):
            try:
                chars.add(bytes([hi, lo]).decode("euc_jp"))
            except UnicodeDecodeError:
                pass
    chars.update(chr(c) for c in range(0xFF61, 0xFFA0))
    chars.update(chr(c) for c in range(0xFF01, 0xFF5F))
    for p in (ROOT / "lib").rglob("*.dart"):
        chars.update(c for c in p.read_text(encoding="utf-8") if ord(c) >= 0x20)
    return chars


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(1)
    src_dir = pathlib.Path(sys.argv[1])
    chars = collect_chars()
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".txt",
                                     delete=False) as f:
        f.write("".join(sorted(chars)))
        text_file = f.name
    for w in WEIGHTS:
        name = f"NotoSansJP-{w}.ttf"
        subprocess.run(
            [
                sys.executable, "-m", "fontTools.subset",
                str(src_dir / name),
                f"--text-file={text_file}",
                f"--output-file={ROOT / 'assets' / 'fonts' / name}",
                "--name-IDs=*", "--name-legacy", "--name-languages=*",
                "--notdef-outline",
            ],
            check=True,
        )
        print(f"{name}: {len(chars)} 文字で出力しました")


if __name__ == "__main__":
    main()
