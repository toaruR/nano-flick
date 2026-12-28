# SPDX-License-Identifier: MIT
"""art/icon.svg を、アプリに入れる 1024×1024 の PNG にする。Chrome と Pillow が要る。

使い方: python tools/make-icon.py [Chrome の場所]
"""
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "App/Assets.xcassets/AppIcon.appiconset/icon.png"
CHROME = sys.argv[1] if len(sys.argv) > 1 else "C:/Program Files/Google/Chrome/Application/chrome.exe"

with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
    page, shot = Path(tmp, "icon.html"), Path(tmp, "icon.png")
    svg = (ROOT / "art/icon.svg").read_text(encoding="utf-8")
    page.write_text(f"<!doctype html><meta charset=utf-8><style>body{{margin:0}}svg{{display:block;width:1024px}}</style>{svg}", encoding="utf-8")
    # 窓の高さは中身より小さくなることがあるので、大きめに撮って切り出す
    subprocess.run([CHROME, "--headless", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--user-data-dir={tmp}/profile", "--window-size=1200,1300", f"--screenshot={shot}", page.as_uri()],
                   check=True, capture_output=True, timeout=60)
    # アイコンに透明は使えないので、RGB で保存する
    Image.open(shot).convert("RGB").crop((0, 0, 1024, 1024)).save(OUT, optimize=True)
