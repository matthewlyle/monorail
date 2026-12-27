#!/usr/bin/env python3
"""Turns words.txt into Say.swift and Say.kt, which every app reads its words from.

--check changes nothing. It fails when they're out of date, a word isn't used, or an app has words of its own.

These can't live in words.txt:
- Siri, Shortcuts and the widgets (ios/Sources/Siri.swift, ios/Both, ios/Live): iOS reads those before the app runs.
- What iOS and Android ask before the app may do something (the Info.plists), and the app's name under its icon.
- Dates, "Liked Songs" as the engine names it (engine/src/likes.rs), and what the playback log says (engine/src/journal.rs).
"""
import glob, os, re, sys
os.chdir(os.path.dirname(os.path.abspath(__file__)) + '/..')
SWIFT, KOTLIN = 'mac/Sources/tinytunes/Shared/Say.swift', 'android/app/src/main/kotlin/com/matthewlyle/tinytunes/Say.kt'

def read():
    out, name = [], None
    for n, l in enumerate(open('words.txt', encoding='utf-8'), 1):
        l = l.rstrip('\n')
        if m := re.fullmatch(r'\[(.+)\]', l): name = m[1]; out.append((name, []))
        elif name and l.strip():
            m = re.fullmatch(r'(\w+) = (.*)', l)
            if not m: sys.exit(f'words.txt:{n}: expected "name = words", got: {l}')
            if any(m[1] == k for _, x in out for k, _ in x): sys.exit(f'words.txt:{n}: {m[1]} is there twice')
            out[-1][1].append((m[1], m[2]))
    return out

def write(words, kotlin):
    def quote(t):
        t = t.replace('\\', '\\\\').replace('"', '\\"')
        if kotlin: t = t.replace('$', '\\$')
        return '"' + re.sub(r'\{(\w+)\}', lambda m: ('${' + m[1] + '}') if kotlin else f'\\({m[1]})', t) + '"'
    def line(k, t):
        holes = list(dict.fromkeys(re.findall(r'\{(\w+)\}', t)))
        if not holes: return f'const val {k} = {quote(t)}' if kotlin else f'static let {k} = {quote(t)}'
        if ' | ' in t:
            one, more = (quote(x).replace('${n}', '${"%,d".format(n)}').replace('\\(n)', '\\(n.formatted())') for x in t.split(' | '))
            if kotlin: return f'fun {k}({", ".join(h + (": Int" if h == "n" else ": Any") for h in holes)}) = if (n == 1) {one} else {more}'
            return f'static func {k}({", ".join("_ " + h + (": Int" if h == "n" else ": some CustomStringConvertible") for h in holes)}) -> String {{ n == 1 ? {one} : {more} }}'
        if kotlin: return f'fun {k}({", ".join(h + ": Any" for h in holes)}) = {quote(t)}'
        return f'static func {k}({", ".join("_ " + h + ": some CustomStringConvertible" for h in holes)}) -> String {{ {quote(t)} }}'
    head = '// Made from words.txt by tools/words.py. Change the words there.\n'
    head += 'package com.matthewlyle.tinytunes\n\nobject Say {' if kotlin else '\nnonisolated enum Say {'
    return head + '\n'.join(f'\n    // {s}\n' + '\n'.join('    ' + line(*w) for w in l) for s, l in words) + '\n}\n'

def strings(s, kotlin):
    """Every string in some code: where it starts and ends, its fixed pieces, and the code between them."""
    out, n = [], len(s)
    def code(i, close):
        deep = 0
        while i < n:
            c = s[i]
            if s.startswith('//', i): i = s.find('\n', i); i = n if i < 0 else i; continue
            if s.startswith('/*', i): i = s.find('*/', i) + 2; continue
            if c == '"': i = string(i); continue
            if kotlin and c == "'": i = s.index("'", i + 2 + (s[i + 1] == '\\')) + 1; continue
            if c in '({[': deep += 1
            if c in ')}]':
                if c == close and deep == 0: return i
                deep -= 1
            i += 1
        return i
    def string(i):
        a, t, p, e = i, '', [], []
        if s.startswith('"""', i): return s.find('"""', i + 3) + 3
        i += 1
        while s[i] != '"':
            start = '${' if kotlin else '\\('
            if s.startswith(start, i): j = code(i + 2, '}' if kotlin else ')'); p.append(t); t = ''; e.append(s[i + 2:j]); i = j + 1
            elif kotlin and s[i] == '$' and re.match(r'[A-Za-z_]', s[i + 1]): m = re.match(r'\w+', s[i + 1:])[0]; p.append(t); t = ''; e.append(m); i += 1 + len(m)
            elif s[i] == '\\': t += s[i:i + 2]; i += 2
            else: t += s[i]; i += 1
        out.append((a, i + 1, p + [t], e)); return i + 1
    code(0, None)
    return out

def sources():
    l = glob.glob('mac/Sources/**/*.swift', recursive=True) + glob.glob('ios/Sources/*.swift') + glob.glob('android/app/src/main/kotlin/**/*.kt', recursive=True)
    return [f for f in l if os.path.basename(f) not in ('Say.swift', 'Say.kt', 'Bench.swift', 'Checks.kt', 'Siri.swift', 'Device.swift')]

# Names the systems and Plex go by, and the log. Nobody reads these in the app.
OURS = re.compile(r'^(CI[A-Z]\w+|AV[A-Z]\w+|SU[A-Z]\w+|Android\w*|X-Plex-.*|Bearer.*|MMM.*|yMMM.*|Mac|Test|SF.*|Accept.*|Content-.*|Range|GET|POST|PUT|DELETE|AES.*|Google.*|Wi-?Fi|Sort)$')

def look(words):
    bad, used = [], set()
    texts = {re.sub(r'\{\w+\}', '{}', t) for _, l in words for _, t in l if re.search('[A-Z ]', t)}
    for f in sources():
        s = open(f, encoding='utf-8').read(); used |= set(re.findall(r'\bSay\.(\w+)', s))
        for a, b, p, e in strings(s, f.endswith('.kt')):
            t = ''.join(p); line = s.count('\n', 0, a) + 1; row = s.splitlines()[line - 1]
            if '// Saved' in row or re.search(r'\b(log|Log)\.\w+\(|NSLog\(|Exception\(|fatalError\(|label = $|print\(', row[:max(0, a - s.rfind('\n', 0, a) - 1)][-60:]): continue
            if '{}'.join(p) in texts or re.search(r'^[A-Z][a-z]|[a-z]\'?[a-z]* [a-z]+ [a-z]', t) and not OURS.match(t) and '_' not in t and '/' not in t: bad.append(f'{f}:{line}: {s[a:b]}')
    return bad, [k for _, l in words for k, _ in l if k not in used]

if __name__ == '__main__':
    words = read(); check = '--check' in sys.argv; late = []
    for f, k in ((SWIFT, False), (KOTLIN, True)):
        new = write(words, k); old = open(f, encoding='utf-8').read() if os.path.exists(f) else ''
        if new != old:
            late.append(f)
            if not check: open(f, 'w', encoding='utf-8').write(new)
    if not check: print('changed ' + ', '.join(late) if late else 'nothing to change')
    bad, idle = look(words)
    if check and late: print('Run python3 tools/words.py: ' + ', '.join(late) + ' is out of date')
    for b in bad: print(b + ' belongs in words.txt')
    for k in idle: print(f'words.txt: nothing uses {k}')
    if bad or idle or check and late: sys.exit(1)
