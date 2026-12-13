#!/usr/bin/env python3
"""Описание последней версии для обновления «Кладовщика» с сайта (APK, Android).

Приложение читает https://agroup14.ru/downloads/android/agroup-kladovshik.json, сравнивает
номер сборки со своим и предлагает «Обновить». Файл пишется при каждой выкладке APK:

    python3 tool/update_feed.py build/app/outputs/flutter-apk/app-release.apk \
        --notes-file notes.txt --out build/agroup-kladovshik.json

Номер версии и сборки берутся из самого APK (aapt2), сумма и размер — из файла.
--min-build N делает обновление обязательным для сборок ниже N (кнопки «Позже» не будет).
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys

AAPT2 = os.environ.get(
    "AAPT2", os.path.expanduser("~/Library/Android/sdk/build-tools/36.0.0/aapt2"))


def apk_version(path):
    out = subprocess.run([AAPT2, "dump", "badging", path], capture_output=True,
                         text=True, check=True).stdout
    m = re.search(r"versionCode='(\d+)' versionName='([^']+)'", out)
    if not m:
        sys.exit("Не удалось прочитать версию из APK")
    return int(m.group(1)), m.group(2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("apk")
    ap.add_argument("--notes", default="")
    ap.add_argument("--notes-file")
    ap.add_argument("--min-build", type=int, default=0)
    ap.add_argument("--out")
    ap.add_argument("--prefix", default="agroup-kladovshik",
                    help="имя файла на сайте")
    a = ap.parse_args()
    build, version = apk_version(a.apk)
    sha = hashlib.sha256()
    with open(a.apk, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            sha.update(chunk)
    notes = a.notes
    if a.notes_file:
        with open(a.notes_file, encoding="utf-8") as f:
            notes = f.read().strip()
    feed = {
        "version": version,
        "build": build,
        # Относительно описания: файл с версией в имени лежит рядом.
        "url": f"{a.prefix}-{version}.apk",
        "sha256": sha.hexdigest(),
        "size": os.path.getsize(a.apk),
        "notes": notes,
        "min_build": a.min_build,
    }
    text = json.dumps(feed, ensure_ascii=False, indent=2) + "\n"
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(text)
    else:
        sys.stdout.write(text)


if __name__ == "__main__":
    main()
