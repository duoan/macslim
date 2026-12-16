#!/usr/bin/env python3
"""把 Localization/en.json 里的英文写进 Localizable.xcstrings。值是 [单数, 复数] 时生成复数变体。"""
import json, sys
CATALOG = 'Localization/Localizable.xcstrings'
cat = json.load(open(CATALOG))
en = json.load(open('Localization/en.json'))
unit = lambda v: {"stringUnit": {"state": "translated", "value": v}}
missing = []
for key, entry in cat['strings'].items():
    if entry.get('extractionState') == 'stale':
        continue
    if key not in en:
        missing.append(key)
        continue
    v = en[key]
    loc = {"variations": {"plural": {"one": unit(v[0]), "other": unit(v[1])}}} if isinstance(v, list) else unit(v)
    entry.setdefault('localizations', {})['en'] = loc
    # 中文就是原文；也写一份，这样应用包里有 zh-Hans.lproj，系统才知道它支持中文
    entry['localizations']['zh-Hans'] = unit(key)
# 源码里已经没有的条目删掉
cat['strings'] = {k: e for k, e in cat['strings'].items() if e.get('extractionState') != 'stale'}
json.dump(cat, open(CATALOG, 'w'), ensure_ascii=False, indent=2, sort_keys=True)
unused = sorted(set(en) - set(cat['strings']))
if unused: print('en.json 里多余的：', *unused, sep='\n  ', file=sys.stderr)
if missing:
    print('还没有英文：', *missing, sep='\n  ', file=sys.stderr)
    sys.exit(1)
print(f'英文齐了：{len(cat["strings"])} 条')
