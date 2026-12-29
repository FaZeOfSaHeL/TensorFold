#!/usr/bin/env python3
"""Regenerate the optional German noun lexicon from the cited OpenThesaurus snapshot."""
from collections import Counter
import hashlib
from pathlib import Path
import re
import sys
import zipfile

src = Path(sys.argv[1])
if hashlib.sha256(src.read_bytes()).hexdigest() != '5f0b61ca1e1216b506c68455a86b825b19d7114cd74446f71416c4fac299bb9b':
    raise ValueError('Expected OpenThesaurus-Textversion.zip of 2026-12-28 23:20')
header = """# OpenThesaurus • Copyright (C) 2003-2025 Daniel Naber and contributors
# https://www.openthesaurus.de/about/download • 2026-12-28 23:20
# Adaptation for TensorFold. Single noun groups only, spellings folded to lowercase,
# qualifiers removed, ambiguous groups and certain usage labels filtered.
# This data file is licensed separately under CC BY-SA 4.0, without warranty.
# https://creativecommons.org/licenses/by-sa/4.0/
"""
with zipfile.ZipFile(src) as z:
    lines = z.read('openthesaurus.txt').decode('utf-8').splitlines()
groups = set()
for line in lines:
    if line.startswith('#'):
        continue
    batch = set()
    for part in line.split(';'):
        if re.search(r'(?i)derb|vulg|obsz|veraltet|abwert|beleid|völk|selt\.|diskrim|ironisch|pej\.', part):
            continue
        token = re.sub(r'\s*\([^)]*\)', '', part).strip()
        if re.fullmatch('[A-ZÄÖÜ][a-zäöüß]{3,30}', token):
            batch.add(token.lower())
    if 1 < len(batch) <= 25:
        groups.add(tuple(sorted(batch)))
freq = Counter(word for group in groups for word in group)
filtered = {tuple(w for w in group if freq[w] <= 6) for group in groups}
valid = sorted(group for group in filtered if len(group) > 1)
data = header + '\n'.join(' '.join(group) for group in valid) + '\n'
Path(sys.argv[2]).write_bytes(data.encode('utf-8'))
print(len(valid), 'noun groups', len({word for group in valid for word in group}), 'forms')
