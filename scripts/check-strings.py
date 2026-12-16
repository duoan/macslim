#!/usr/bin/env python3
"""列出源码里没有走翻译的中文字符串（和 build/stringsdata 里抽到的位置对比）。"""
import glob, plistlib, re, sys, os
lit = re.compile(r'"(?:[^"\\]|\\.)*"')
han = re.compile(r'[一-鿿]')
extracted = {}
for f in glob.glob('build/stringsdata/*.stringsdata'):
    d = plistlib.load(open(f, 'rb')) if open(f,'rb').read(6) == b'bplist' else None
    if d is None:
        import json; d = json.load(open(f))
    src = os.path.basename(d['source'])
    for table in d['tables'].values():
        for e in table:
            extracted.setdefault((src, e['location']['startingLine']), 0)
            extracted[(src, e['location']['startingLine'])] += 1
missing = 0
for f in sorted(glob.glob('Sources/DeepClean*/**/*.swift', recursive=True)):
    for i, line in enumerate(open(f), 1):
        if line.strip().startswith('//'): continue
        n = sum(1 for m in lit.finditer(line) if han.search(m.group(0)))
        if n and extracted.get((os.path.basename(f), i), 0) < n:
            missing += 1
            print(f"{f}:{i}: {line.strip()[:140]}")
print(f"没走翻译的行：{missing}", file=sys.stderr)
