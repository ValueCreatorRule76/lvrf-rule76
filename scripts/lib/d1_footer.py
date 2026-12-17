#!/usr/bin/env python3
"""§44 (D1, Brad 17 Dec 2026): the record line in each printed PDF, on US Letter and on A4.

For every page of every PDF given:
  - the footer (the lowest line saying "printed", with the lines touching it; the page number apart) is found, and
    its print date reads whole on one line, as pdftotext gives it;
  - every date in the footer is whole: as many dates are found line by line as in the joined text, and no U+2060 or
    U+00A0 is left in the text;
  - every footer word lies inside the page and clear of "Page N of M": no line is clipped.
Prints PASS/FAIL per PDF with its counts, then DONE.

  python3 -I scripts/lib/d1_footer.py <pdf> [<pdf> ...]
"""
import html
import re
import subprocess
import sys

# A date as a footer prints one: 2026-12-17, or 17 Dec 2026.
DATE = re.compile(r'\d{4}-\d{2}-\d{2}|\b\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4}\b')
PRINTED = re.compile(r'\b[Pp]rinted (\d{4}-\d{2}-\d{2}|\d{1,2} [A-Z][a-z]{2} \d{4})')
GAP_PT = 6  # lines of one footer sit closer than this


def pages(pdf):
    out = subprocess.run(['pdftotext', '-bbox-layout', pdf, '-'], capture_output=True, text=True, check=True).stdout
    for pm in re.finditer(r'<page width="([\d.]+)" height="([\d.]+)">(.*?)</page>', out, re.S):
        w, h, body = float(pm.group(1)), float(pm.group(2)), pm.group(3)
        lines = []
        for lm in re.finditer(r'<line xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</line>', body, re.S):
            words = [(float(a), float(b), float(c), float(d), html.unescape(t)) for a, b, c, d, t in
                     re.findall(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</word>', lm.group(5), re.S)]
            lines.append((float(lm.group(1)), float(lm.group(2)), float(lm.group(3)), float(lm.group(4)), words))
        yield w, h, lines


def footer_block(lines):
    """The footer: the lowest line that says "printed", and the lines touching it above and below (the page number
    apart). A margin box or a table footer prints its rows together, so a gap ends the block."""
    is_pno = lambda l: ' '.join(x[4] for x in l[4]).startswith('Page ')
    body = sorted([l for l in lines if not is_pno(l)], key=lambda l: l[1])
    hits = [i for i, l in enumerate(body) if re.search(r'\b[Pp]rinted\b', ' '.join(x[4] for x in l[4]))]
    if not hits:
        return [], [l for l in lines if is_pno(l)]
    i = j = hits[-1]
    while i > 0 and body[i][1] - body[i - 1][3] < GAP_PT:
        i -= 1
    while j < len(body) - 1 and body[j + 1][1] - body[j][3] < GAP_PT:
        j += 1
    return body[i:j + 1], [l for l in lines if is_pno(l)]


def check(pdf):
    bad = []
    n_pages = 0
    for i, (w, h, lines) in enumerate(pages(pdf), 1):
        n_pages += 1
        rec, pno = footer_block(lines)
        text = [' '.join(x[4] for x in l[4]) for l in rec]
        if not rec:
            bad.append(f'p{i}: no record line with its print date')
            continue
        if not PRINTED.search(' '.join(text)):
            bad.append(f'p{i}: the print date is not whole: {" / ".join(text)[-160:]!r}')
        whole, by_line = len(DATE.findall(' '.join(text))), sum(len(DATE.findall(t)) for t in text)
        if whole != by_line:
            bad.append(f'p{i}: {whole - by_line} footer date(s) broken across lines: {" / ".join(text)[-200:]!r}')
        if any('\u2060' in t or '\u00a0' in t for t in text):
            bad.append(f'p{i}: a joiner character is left in the footer')
        py0 = min((p[1] for p in pno), default=h)
        py1 = max((p[3] for p in pno), default=0)
        px = min((p[0] for p in pno), default=w)
        for l in rec:
            for (x0, y0, x1, y1, t) in l[4]:
                if x0 < 0 or y0 < 0 or x1 > w or y1 > h:
                    bad.append(f'p{i}: "{t}" lies outside the page ({x0:.0f},{y0:.0f})–({x1:.0f},{y1:.0f}) on {w:.0f}×{h:.0f}')
                elif x1 > px and y1 > py0 and y0 < py1:
                    bad.append(f'p{i}: "{t}" runs into the page number')
    return n_pages, bad


fails = 0
def cmap(path):
    """The code points a TrueType font's cmap maps (formats 4 and 12)."""
    import struct
    b = open(path, 'rb').read()
    n = struct.unpack('>H', b[4:6])[0]
    off = next(struct.unpack('>I', b[12 + 16 * i + 8:12 + 16 * i + 12])[0] for i in range(n) if b[12 + 16 * i:16 + 16 * i] == b'cmap')
    cps = set()
    for i in range(struct.unpack('>H', b[off + 2:off + 4])[0]):
        s = off + struct.unpack('>I', b[off + 8 + 8 * i:off + 12 + 8 * i])[0]
        fmt = struct.unpack('>H', b[s:s + 2])[0]
        if fmt == 4:
            k = struct.unpack('>H', b[s + 6:s + 8])[0]
            ends = struct.unpack('>%dH' % (k // 2), b[s + 14:s + 14 + k])
            starts = struct.unpack('>%dH' % (k // 2), b[s + 16 + k:s + 16 + 2 * k])
            for a, e in zip(starts, ends): cps.update(range(a, e + 1))
        elif fmt == 12:
            for g in range(struct.unpack('>I', b[s + 12:s + 16])[0]):
                a, e, _ = struct.unpack('>III', b[s + 16 + 12 * g:s + 28 + 12 * g]); cps.update(range(a, e + 1))
    return cps


# --outside FONT: the characters of stdin's text that FONT does not draw, each with its count.
if len(sys.argv) == 3 and sys.argv[1] == '--outside':
    have = cmap(sys.argv[2])
    seen = {}
    for ch in sys.stdin.read():
        if ord(ch) > 0x20 and ord(ch) not in have: seen[ch] = seen.get(ch, 0) + 1
    print(', '.join(f'U+{ord(c):04X} {c} ×{n}' for c, n in sorted(seen.items())) or 'none')
    sys.exit(0)

# --faces FONT PDF...: every print lists only the app's faces (Barlow, Barlow Condensed, Bebas Neue) and Menlo, where code
# is printed; any other face, or any Type 3 font, fails, named with its pages and the characters FONT (Barlow) does not
# draw (LVRF_PLAN §44, Test 10 as amended by Brad's Gate A ruling, 17 Dec 2026).
APP_FACE = re.compile(r'^(Barlow|BarlowCondensed|BebasNeue|Menlo)-[A-Za-z]+$')


def fonts(pdf, page=None):
    args = ['pdffonts'] + (['-f', str(page), '-l', str(page)] if page else []) + [pdf]
    rows = subprocess.run(args, capture_output=True, text=True, check=True).stdout.splitlines()
    spans = [m.span() for m in re.finditer(r'-+', rows[1])]
    out = []
    for r in rows[2:]:
        name, ftype = r[spans[0][0]:spans[0][1]].strip(), r[spans[1][0]:spans[1][1]].strip()
        out.append((re.sub(r'^[A-Z]{6}\+', '', name), ftype))
    return out


if len(sys.argv) >= 4 and sys.argv[1] == '--faces':
    have, fails = cmap(sys.argv[2]), 0
    for pdf in sys.argv[3:]:
        name = pdf.rsplit('/', 1)[-1]
        found = fonts(pdf)
        wrong = sorted({f'{n} ({t})' for n, t in found if t == 'Type 3' or not APP_FACE.match(n)})
        if not wrong:
            print(f'PASS  faces: {name}: only the app\'s faces: {", ".join(sorted({n for n, _ in found}))}; no Type 3')
            continue
        fails += 1
        npages = int(re.search(r'^Pages:\s+(\d+)', subprocess.run(['pdfinfo', pdf], capture_output=True, text=True).stdout, re.M).group(1))
        where = [str(p) for p in range(1, npages + 1) if any(t == 'Type 3' or not APP_FACE.match(n) for n, t in fonts(pdf, p))]
        text = subprocess.run(['pdftotext', pdf, '-'], capture_output=True, text=True).stdout
        seen = {}
        for ch in text:
            if ord(ch) > 0x20 and ord(ch) not in have: seen[ch] = seen.get(ch, 0) + 1
        chars = ', '.join(f'U+{ord(c):04X} {c} ×{k}' for c, k in sorted(seen.items())) or 'none'
        print(f'FAIL  faces: {name}: another face or a Type 3 font: {"; ".join(wrong)} on page(s) {", ".join(where)}; characters Barlow does not draw: {chars}')
    print(f'faces: {len(sys.argv) - 3 - fails} passed, {fails} failed')
    print('DONE')
    sys.exit(0)

# --forced DIR: for each <name>.json ({date}) and its US Letter and A4 PDFs from d1_dates.mjs force: the line holding the
# marker "zq" and its run of i's must end there. The whole date on it means the force did not hold (a failure of the
# check, not a pass); anything after the run (a date's first part, "2026-" or "26") means the date broke there.
if len(sys.argv) == 3 and sys.argv[1] == '--forced':
    import glob, json
    fails, n = 0, 0
    for j in sorted(glob.glob(sys.argv[2] + '/*.json')):
        name, date = j.rsplit('/', 1)[-1][:-5], json.load(open(j))['date']
        for size in ('letter', 'a4'):
            n += 1
            lines = subprocess.run(['pdftotext', '-layout', f'{sys.argv[2]}/{name}.{size}.pdf', '-'], capture_output=True, text=True).stdout.split('\n')
            line = next((l for l in lines if 'zq' in l), None)
            if line is None:
                fails += 1; print(f'FAIL  forced: {name}.{size}: the marker is not in the text'); continue
            after = re.sub(r'^zqi*', '', line[line.index('zq'):]).strip()
            if date in after:
                fails += 1; print(f'FAIL  forced: {name}.{size}: {date} is whole on the marker\'s line: the force did not hold'); continue
            if after:
                fails += 1; print(f'FAIL  forced: {name}.{size}: {date} broken: the marker\'s line ends "{after}"'); continue
            later = '\n'.join(lines[lines.index(line) + 1:])
            ok = date in later
            fails += not ok
            print(f'PASS  forced: {name}.{size}: {date} moved whole past the line end, the marker\'s line ending at the marker' if ok
                  else f'FAIL  forced: {name}.{size}: {date} is not whole anywhere after the marker')
    print(f'forced: {n - fails} passed, {fails} failed')
    print('DONE')
    sys.exit(0)

for pdf in sys.argv[1:]:
    n, bad = check(pdf)
    if bad:
        fails += 1
        print(f'FAIL  footer: {pdf.rsplit("/", 1)[-1]}: {len(bad)} finding(s) on {n} page(s)')
        for b in bad[:12]:
            print(f'        {b}')
    else:
        print(f'PASS  footer: {pdf.rsplit("/", 1)[-1]}: {n} page(s), every footer date whole, every line inside the page')
print(f'footer: {len(sys.argv) - 1 - fails} passed, {fails} failed')
print('DONE')
