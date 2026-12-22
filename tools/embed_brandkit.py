#!/usr/bin/env python3
"""Bakes brandkit.json into Sources/PaperFinder/BrandDefaults.swift (the built-in defaults),
and checks that it matches the schema in BrandKit.swift. build.sh runs this automatically."""
import json, re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
src = (root / "brandkit.json").read_text(encoding="utf-8")
try:
    data = json.loads(src)
except json.JSONDecodeError as e:
    sys.exit(f"brandkit.json is not valid JSON: {e}")
if '"""' in src:
    sys.exit('brandkit.json must not contain three double quotes in a row')

swift = (root / "Sources/PaperFinder/BrandKit.swift").read_text()
structs = {}
for m in re.finditer(r"struct (\w+): Codable \{(.*?)\n\}", swift, re.S):
    structs[m.group(1)] = dict(re.findall(r"var (\w+): ([\w\[\]: ]+)", m.group(2)))

problems = []
def check(name, obj, path):
    fields = structs[name]
    keys = {k for k in obj if not k.startswith("_")}
    if keys != set(fields):
        problems.append(f"{path}: unknown keys {sorted(keys - set(fields))}, missing keys {sorted(set(fields) - keys)}")
    for k, t in fields.items():
        if k not in obj:
            continue
        if t in structs:
            check(t, obj[k], f"{path}.{k}")
        elif t == "[MoreLink]":
            for i, item in enumerate(obj[k]):
                check("MoreLink", item, f"{path}.{k}[{i}]")
check("BrandKit", data, "brandkit.json")
if problems:
    sys.exit("brandkit.json doesn't match the app's schema:\n  " + "\n  ".join(problems))

out = root / "Sources/PaperFinder/BrandDefaults.swift"
out.write_text(
    "// Generated from brandkit.json by tools/embed_brandkit.py. Don't edit by hand.\n"
    'enum BrandDefaults {\n    static let json = #"""\n' + src + '"""#\n}\n',
    encoding="utf-8")
print("Embedded brandkit.json as the built-in defaults")
