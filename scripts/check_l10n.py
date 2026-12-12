#!/usr/bin/env python3
# Checks the interface language files: same keys in every language, same {1} placeholders,
# and every L("key") used in the code exists. Usage: python3 scripts/check_l10n.py .
import json, re, sys, pathlib, collections
root = pathlib.Path(sys.argv[1])
langdir = root/"HintCardsCore/Sources/HintCardsCore/Languages"
data = {}
for f in sorted(langdir.glob("*.json")):
    raw = f.read_text("utf-8")
    top = json.loads(raw, object_pairs_hook=lambda p: p)
    pairs = dict(top)["strings"]
    keys = [k for k,_ in pairs]
    dups = [k for k,c in collections.Counter(keys).items() if c>1]
    d = dict(pairs)
    empty = [k for k,v in d.items() if isinstance(v,str) and not v.strip()]
    data[f.stem] = d
    print(f"{f.name}: {len(d)} keys, dup={dups[:5]}, empty={len(empty)} {empty[:5]}")
allk = set().union(*[set(d) for d in data.values()])
for lang,d in data.items():
    miss = sorted(allk-set(d))
    print(f"missing in {lang}: {len(miss)} {miss[:15]}")
# placeholder consistency
ph = re.compile(r"\{\d+\}")
bad=[]
for k in data["ru"]:
    s=set(ph.findall(str(data["ru"][k])))
    for lang,d in data.items():
        if k in d and set(ph.findall(str(d[k])))!=s: bad.append((lang,k))
print("placeholder mismatches:", len(bad), bad[:10])
# usages
lit = re.compile(r'\bL\(\s*"((?:[^"\\]|\\.)*)"')
dyn = re.compile(r'\bL\(\s*(?!")([^,)]+)')
used=collections.defaultdict(list); interp=[]; dynamic=[]
for sub in ["Sources","HintCardsCore/Sources","iOS","HintVoice/Sources"]:
    for f in (root/sub).rglob("*.swift"):
        for i,line in enumerate(f.read_text("utf-8").splitlines(),1):
            for m in lit.finditer(line):
                k=m.group(1)
                if "\\(" in k: interp.append((str(f.relative_to(root)),i,k))
                else: used[k].append(f"{f.relative_to(root)}:{i}")
            for m in dyn.finditer(line):
                if "func L" in line: continue
                dynamic.append((str(f.relative_to(root)),i,m.group(1).strip()))
ru=set(data["ru"])
# a key ending in "_" or "." is a prefix joined at run time, e.g. L("editor.pos_" + name)
missing={k:v for k,v in used.items() if k not in ru and not k.endswith(("_", "."))}
print(f"literal keys used: {len(used)}; missing in ru.json: {len(missing)}")
for k,v in list(missing.items())[:20]: print("  MISSING", k, v[:2])
print(f"interpolated keys: {len(interp)}"); [print("  ",x) for x in interp[:20]]
print(f"dynamic L(expr) calls: {len(dynamic)}"); [print("  ",x) for x in dynamic[:20]]
# unused: not literal-used, and not matched by an interpolated prefix
prefixes=[k.split("\\(")[0] for _,_,k in interp]
# also any string literal mention of the key anywhere in swift (keys passed as data)
alltext="\n".join(p.read_text("utf-8") for sub in ["Sources","HintCardsCore/Sources","iOS","HintVoice/Sources"] for p in (root/sub).rglob("*.swift"))
unused=[k for k in ru if k not in used and not any(k.startswith(p) for p in prefixes if p)]
unused_strict=[k for k in unused if f'"{k}"' not in alltext]
print(f"ru keys not used via literal L(): {len(unused)}; of these not mentioned as any string literal: {len(unused_strict)}")
print("  examples:", unused_strict[:25])

# Exit code for CI: fail when a language misses keys, placeholders differ, or code uses a key ru.json lacks.
problems = sum(len(allk - set(d)) for d in data.values()) + len(bad) + len(missing)
sys.exit(1 if problems else 0)
