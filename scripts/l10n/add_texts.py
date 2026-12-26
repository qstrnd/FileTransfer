#!/usr/bin/env python3
"""Adds new texts in all languages, without touching the others.

    scripts/l10n/add_texts.py new.json

new.json: {"English text": ["de", "es", "fr", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans", "ar"], …}
An optional second argument names another catalog, e.g. TransferWidget/Localizable.xcstrings;
those texts aren't added to translations.py.
"""
import json
import pathlib
import sys

LANGUAGES = ["de", "es", "fr", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans", "ar"]
root = pathlib.Path(__file__).resolve().parents[2]
new = json.loads(pathlib.Path(sys.argv[1]).read_text())
main = root / "FileTransfer/Localizable.xcstrings"
path = root / sys.argv[2] if len(sys.argv) > 2 else main
catalog = json.loads(path.read_text())
for key, values in new.items():
    assert len(values) == len(LANGUAGES), key
    catalog["strings"][key] = {"extractionState": "manual", "localizations": {
        language: {"stringUnit": {"state": "translated", "value": value}} for language, value in zip(LANGUAGES, values)}}
path.write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n")

if path == main:
    for name, line in (
        ("translations.py", lambda values: json.dumps(values[:-1], ensure_ascii=False)),
        ("translations_ar.py", lambda values: json.dumps(values[-1], ensure_ascii=False)),
    ):
        file = root / "scripts/l10n" / name
        lines = file.read_text().split("\n")
        at = next(index for index, text in enumerate(lines) if text.startswith('    "Send files": ')) + 1
        known = "\n".join(lines)
        lines[at:at] = [f"    {json.dumps(key, ensure_ascii=False)}: {line(values)}," for key, values in new.items()
                        if f"    {json.dumps(key, ensure_ascii=False)}: " not in known]
        file.write_text("\n".join(lines))
