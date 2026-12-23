#!/usr/bin/env python3
"""Regenerates the String Catalogs from translations.py.

Usage:
    python3 scripts/l10n/build_catalogs.py [--check KEYS_JSON]

--check takes a JSON file of {target: {key: comment}} extracted from the build's
.stringsdata files and fails if any extracted key has no entry here.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from translations import (LANGS, T, P, SUBST, DO_NOT_TRANSLATE, WIDGET_T, WIDGET_P,
                          WIDGET_DNT, INFOPLIST, SHARE_T)
from translations_ar import AR_T, AR_P, AR_SUBST, AR_WIDGET_T, AR_INFOPLIST, AR_SHARE_T

# Plural keys used only by the Live Activity widget.
WIDGET_ONLY = {"Receiving %lld items"}

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def plural(forms):
    return {"variations": {"plural": {cat: unit(v) for cat, v in forms.items()}}}


def catalog(strings, plurals, substs, dnt, ar_strings, ar_plurals, ar_substs):
    out = {}
    for key, values in strings.items():
        if values is None:
            continue
        assert len(values) == len(LANGS), key
        assert key in ar_strings, f"no Arabic for {key!r} in translations_ar.py"
        out[key] = {"localizations": {lang: unit(v) for lang, v in zip(LANGS, values)}}
        out[key]["localizations"]["ar"] = unit(ar_strings[key])
    for key, langs in plurals.items():
        assert key in ar_plurals, f"no Arabic plural for {key!r} in translations_ar.py"
        langs = {**langs, "ar": ar_plurals[key]}
        out[key] = {"localizations": {lang: plural(forms) for lang, forms in langs.items()}}
    for key, (name, arg_num, langs) in substs.items():
        assert key in ar_substs, f"no Arabic for {key!r} in translations_ar.py"
        langs = {**langs, "ar": ar_substs[key]}
        locs = {}
        for lang, (pattern, forms) in langs.items():
            locs[lang] = {
                "stringUnit": {"state": "translated", "value": pattern},
                "substitutions": {name: {
                    "argNum": arg_num,
                    "formatSpecifier": "lld",
                    "variations": {"plural": {c: unit(v) for c, v in forms.items()}},
                }},
            }
        out[key] = {"localizations": locs}
    for key in dnt:
        out[key] = {"shouldTranslate": False}
    return {"sourceLanguage": "en", "strings": dict(sorted(out.items())), "version": "1.0"}


def write(path, data):
    with open(os.path.join(ROOT, path), "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=False)
        f.write("\n")


def main():
    app_plurals = {k: v for k, v in P.items() if k not in WIDGET_ONLY}
    app = catalog(T, app_plurals, SUBST, DO_NOT_TRANSLATE, AR_T, AR_P, AR_SUBST)
    widget = catalog(WIDGET_T, WIDGET_P, {}, WIDGET_DNT, AR_WIDGET_T, AR_P, {})
    share = catalog(SHARE_T, {}, {}, set(), AR_SHARE_T, {}, {})
    info = {"sourceLanguage": "en", "version": "1.0", "strings": {
        key: {"comment": "Info.plist", "extractionState": "manual",
              "localizations": {"en": unit(src), **{l: unit(v) for l, v in zip(LANGS, values)},
                                "ar": unit(AR_INFOPLIST[key])}}
        for key, (src, values) in INFOPLIST.items()}}

    if "--check" in sys.argv:
        extracted = json.load(open(sys.argv[sys.argv.index("--check") + 1]))
        missing = {
            "FileTransfer": sorted(set(extracted.get("FileTransfer", {})) - set(app["strings"])),
            "TransferWidget": sorted(set(extracted.get("TransferWidget", {})) - set(widget["strings"])),
            "ShareExtension": sorted(set(extracted.get("ShareExtension", {})) - set(share["strings"])),
        }
        stale = sorted(set(app["strings"]) - set(extracted.get("FileTransfer", {})))
        if stale:
            print("note: catalog keys no longer in code:", stale)
        if any(missing.values()):
            print("missing translations:", json.dumps(missing, ensure_ascii=False, indent=1))
            sys.exit(1)

    write("FileTransfer/Localizable.xcstrings", app)
    write("FileTransfer/InfoPlist.xcstrings", info)
    write("TransferWidget/Localizable.xcstrings", widget)
    write("ShareExtension/Localizable.xcstrings", share)
    print(f"wrote {len(app['strings'])} app, {len(widget['strings'])} widget, "
          f"{len(share['strings'])} share extension, "
          f"{len(info['strings'])} Info.plist strings × {len(LANGS) + 1} languages")


if __name__ == "__main__":
    main()
