"""Build App/Resources/missions.json from Bulbapedia's TCG Pocket expansion pages.

Usage:
    python3 scripts/build_missions.py download   # fetch wikitext into .missions-cache/
    python3 scripts/build_missions.py images     # resolve card image files, fetch reward icons
    python3 scripts/build_missions.py tcgdex     # note which cards TCGdex has images for
    python3 scripts/build_missions.py build      # parse cache and write App/Resources/missions.json

Each expansion page lists its missions in the "Missions" section: Themed Collections, with secret
(hidden) ones after a "Secret Missions" row. Deck Missions ended with Dual Fusion and are not kept;
Dex Missions were removed from the game on April 28, 2026. Tables collapsed by default hold removed
missions and are skipped.

Requirements keep the page's structure:
- a group is either "all of these" or "N of these" ("5 in any combination of:", "1 of the following:")
- a slot is one requirement line: card options joined by "or", each option with every accepted card
  number (alternate rarities of the same card), plus a count for "×3"
- lines without a card ("1 of any Psychic Pokémon cards ...") are kept as text slots
"""
import hashlib, json, re, sys, time, urllib.parse, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / '.missions-cache'
OUT = ROOT / 'App' / 'Resources' / 'missions.json'
ICONS = ROOT / 'App' / 'Resources' / 'Rewards'
IMAGES = CACHE / 'images.json'
API = 'https://bulbapedia.bulbagarden.net/w/api.php?'
AGENT = {'User-Agent': 'PocketBinderMissionList/2.0'}

SETS = [
    ('A1', 'Genetic Apex'), ('A1a', 'Mythical Island'), ('A2', 'Space-Time Smackdown'),
    ('A2a', 'Triumphant Light'), ('A2b', 'Shining Revelry'), ('A3', 'Celestial Guardians'),
    ('A3a', 'Extradimensional Crisis'), ('A3b', 'Eevee Grove'), ('A4', 'Wisdom of Sea and Sky'),
    ('A4a', 'Secluded Springs'), ('A4b', 'Deluxe Pack: ex'), ('B1', 'Mega Rising'),
    ('B1a', 'Crimson Blaze'), ('B2', 'Fantastical Parade'), ('B2a', 'Paldean Wonders'),
    ('B2b', 'Mega Shine'), ('B3', 'Pulsing Aura'), ('B3a', 'Paradox Drive'),
    ('B3b', 'Everyday Wonders'), ('B4', 'Ruler of the Skies'), ('B4a', "Team Rocket's Ambition"),
    ('B4b', 'Deluxe Pack: Mega'), ('C1', 'Dual Fusion'), ('C2', 'Legend of the Silver Ocean'), ('SP1', 'First Partners'),
]
CODE = {name: code for code, name in SETS}
# 여러 확장팩의 카드를 모으는 미션. Bulbapedia "Mission (TCG Pocket)" 문서의 Themed Collections 절에 있습니다.
# (코드, 이름, 문서 속 굵은 제목). 앱에서는 B는 B 시리즈 안에, MS는 "여러 시리즈"로 묶습니다.
SERIES_SETS = [('B', 'B Series', 'B Series'), ('MS', 'Multiple Series', 'Multiple Series')]
SERIES_PAGE = 'Mission (TCG Pocket)'
PROMOS = {'Promo-A': 'P-A', 'Promo-B': 'P-B'}
CODE.update(PROMOS)
SET_ORDER = [c for c, _ in SETS if c[0] == 'A'] + [c for c, _ in SETS if c[0] == 'B'] + ['B'] + \
            [c for c, _ in SETS if c[0] not in 'AB' and not c.startswith('SP')] + ['MS'] + \
            [c for c, _ in SETS if c.startswith('SP')]
RARITY = {'Diamond': '◆', 'Star': '★', 'Crown': '♛', 'Shiny': '✦'}
TCGDEX = CACHE / 'tcgdex.json'
TCGDEX_SETS = ['A1', 'A1a', 'A2', 'A2a', 'A2b', 'A3', 'A3a', 'A3b', 'A4', 'A4a', 'B1', 'B1a', 'B2', 'B2a',
               'A4b', 'B2b', 'B3', 'B3a', 'B3b', 'B4', 'B4a', 'B4b', 'C1', 'C2']

# Bulbapedia 표기가 게임 속 이름과 다른 미션. (확장팩, Bulbapedia 이름) → 게임 속 이름
TITLE_FIXES = {
    ('B3b', 'Collect ★ card!'): 'Collect 1 ★ card!',
}


def api(**params):
    params.update(format='json', formatversion=2)
    request = urllib.request.Request(API + urllib.parse.urlencode(params), headers=AGENT)
    for attempt in range(4):
        try:
            return json.load(urllib.request.urlopen(request, timeout=40))
        except Exception:
            if attempt == 3:
                raise
            time.sleep(2 + attempt * 3)


def download():
    CACHE.mkdir(exist_ok=True)
    for code, name in SETS:
        data = api(action='parse', page=f'{name} (TCG Pocket)', prop='wikitext|revid', redirects=1)['parse']
        (CACHE / f'{code}.json').write_text(json.dumps(data, ensure_ascii=False))
        print(code, data['title'], data.get('revid'))
        time.sleep(1)
    data = api(action='parse', page=SERIES_PAGE, prop='wikitext|revid', redirects=1)['parse']
    (CACHE / 'series.json').write_text(json.dumps(data, ensure_ascii=False))
    print('series', data['title'], data.get('revid'))


def tcgdex():
    """Record which cards TCGdex has images for. The app tries TCGdex first, then Bulbapedia."""
    found = {}
    for code in TCGDEX_SETS:
        request = urllib.request.Request(f'https://api.tcgdex.net/v2/en/sets/{code}', headers=AGENT)
        try:
            data = json.load(urllib.request.urlopen(request, timeout=40))
        except Exception as error:
            print(code, 'skipped', error)
            continue
        found[code] = sorted(c['localId'] for c in data.get('cards', []) if c.get('image'))
        print(code, len(found[code]))
        time.sleep(0.3)
    TCGDEX.write_text(json.dumps(found))


# ---------------------------------------------------------------- wikitext helpers

def split_args(body):
    """Split template arguments on top-level pipes."""
    args, depth, current, i = [], 0, '', 0
    while i < len(body):
        two = body[i:i + 2]
        if two in ('{{', '[['):
            depth += 1; current += two; i += 2; continue
        if two in ('}}', ']]'):
            depth -= 1; current += two; i += 2; continue
        if body[i] == '|' and depth == 0:
            args.append(current); current = ''
        else:
            current += body[i]
        i += 1
    args.append(current)
    named_re = re.compile(r'^\s*(\w+)\s*=(.*)$', re.S)
    positional = [a for a in args if not named_re.match(a)]
    named = dict(named_re.match(a).groups() for a in args if named_re.match(a))
    return positional, named


def rarity(args):
    symbol = RARITY.get(args[0], args[0])
    return symbol * int(args[1]) if len(args) > 1 and args[1].isdigit() else symbol


def render_template(body):
    positional, named = split_args(body)
    name = positional[0].strip()
    args = [render(a).strip() for a in positional[1:]]
    if name == 'TCG ID':
        return args[1] if len(args) > 1 else ''
    if name == 'TCGPocketItem':
        label = args[1] if len(args) > 1 else args[0]
        num = named.get('num')
        return label + (f' ×{num.strip()}' if num else '')
    if name.lower() == 'rar/tcgp':
        return rarity(args)
    if name in ('ct', 'TCG Icon', 'type', 'tc'):
        return args[0] if args else ''
    if name in ('e', 'TCGP Icon'):
        return ''
    return args[-1] if args else ''


def render(text):
    text = re.sub(r'<!--.*?-->', '', text, flags=re.S)
    while True:  # 안쪽 템플릿부터 풀어 냅니다.
        new = re.sub(r'\{\{((?:(?!\{\{|\}\}).)*)\}\}', lambda m: render_template(m.group(1)), text, flags=re.S)
        if new == text:
            break
        text = new
    text = re.sub(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]', r'\1', text)
    text = re.sub(r"'''?", '', text)
    text = re.sub(r'<br\s*/?>', '\n', text)
    text = re.sub(r'<[^>]+>', '', text)
    text = text.replace('&nbsp;', ' ')
    lines = [re.sub(r'[ \t]+', ' ', line).strip() for line in text.split('\n')]
    return '\n'.join(line for line in lines if line)


def templates(text, name):
    """Yield (start, end, body) of each top-level {{name|...}} in text."""
    for m in re.finditer(r'\{\{' + re.escape(name) + r'\s*\|', text):
        depth, i = 0, m.start()
        while i < len(text):
            if text.startswith('{{', i): depth += 1; i += 2; continue
            if text.startswith('}}', i):
                depth -= 1; i += 2
                if depth == 0: break
                continue
            i += 1
        yield m.start(), i, text[m.start() + 2:i - 2]


def page(code):
    return json.loads((CACHE / f'{code}.json').read_text())


# ---------------------------------------------------------------- card catalog

def card_list(code):
    """Return {number: (name, type, rarity)} from the expansion's "Card list" table."""
    text = page(code)['wikitext']
    start = re.search(r'^==\s*Card list\s*==\s*$', text, re.M)
    end = re.search(r'^==[^=].*$', text[start.end():], re.M)
    section = text[start.end(): start.end() + end.start()]
    cards = {}
    for line in section.split('\n'):
        m = re.match(r'^\|\s*(\d+)(?:/\d+)?\s*\|\|(.*)$', line)
        if not m:
            continue
        cells = [c.strip() for c in m.group(2).split('||')]
        ident = re.search(r'\{\{TCG ID\|([^|}]*)\|([^|}]*)\|(\d+)', cells[0])
        if not ident:
            continue
        # 두 타입 카드는 아이콘이 나란히 두 개 있습니다 → "Psychic/Fighting"
        kind = '/'.join(render('{{TCG Icon|' + i + '}}') for i in re.findall(r'\{\{TCG Icon\|([^}]*)\}\}', cells[1])) \
            if len(cells) > 1 else ''
        rar = ''
        if len(cells) > 2:
            r = re.search(r'\{\{[Rr]ar/TCGP\|([^}]*)\}\}', cells[2])
            rar = rarity(r.group(1).split('|')) if r else render(cells[2])
        cards[int(m.group(1))] = (ident.group(2).strip(), kind, rar)
    return cards


def pack_table(code):
    """Return (pack names, {number: [pack index]}). Sets sold as one pack have no pack columns → ([], {})."""
    text = page(code)['wikitext']
    header = re.search(r'\{\{TCG Set List/header/packs\|([^}]*)\}\}', text)
    if not header:
        return [], {}
    packs = [a.strip() for a in header.group(1).split('|') if '=' not in a]
    table = {}
    for m in re.finditer(r'^\|\s*(\d+)/\d+\s*\|\|(.*)$', text, re.M):
        cells = [c.strip().lower() for c in m.group(2).split('||')][3:]
        table[int(m.group(1))] = [i for i, c in enumerate(cells[:len(packs)]) if '{{yes}}' in c]
    return packs, table


def set_size(code):
    """Official card count, the 226 of "001/226"."""
    m = re.search(r'^\|\s*\d+/(\d+)\s*\|\|', page(code)['wikitext'], re.M)
    return int(m.group(1)) if m else None


# ---------------------------------------------------------------- missions

def parse_option(text, set_code):
    """'{{TCG ID|Set|Name|94}} (#094, #259 or #281)' → {'name', 'cards'}."""
    ident = re.search(r'\{\{TCG ID\|([^|}]*)\|([^|}]*)\|(\d+)[^}]*\}\}', text)
    if not ident:
        return None
    code = CODE.get(ident.group(1).strip(), set_code)
    numbers = []
    after = text[ident.end():]
    paren = re.match(r'\s*\(([^)]*)\)', after)
    if paren:
        numbers = [f'{code}-{int(n):03d}' for n in re.findall(r'#\s*(\d+)', paren.group(1))]
        # 여러 확장팩 미션은 "066/B3 or 094/P-B"처럼 번호/확장팩으로 적습니다.
        numbers += [f'{c}-{int(n):03d}' for n, c in re.findall(r'(\d+)\s*/\s*([A-Za-z0-9-]+)', paren.group(1))]
    if not numbers:
        numbers = [f'{code}-{int(ident.group(3)):03d}']
    return dict(name=ident.group(2).strip(), cards=list(dict.fromkeys(numbers)))


def parse_slot(line, set_code):
    """One requirement line → a slot: card options (any one counts) and how many are needed."""
    count = 1
    m = re.search(r'×\s*(\d+)\s*$', line.strip())
    if m:
        count = int(m.group(1))
        line = line.strip()[:m.start()]
    parts = list(templates(line, 'TCG ID'))
    if not parts:
        return dict(text=render(line))
    options, cut = [], [p[0] for p in parts] + [len(line)]
    for i in range(len(parts)):
        option = parse_option(line[cut[i]:cut[i + 1]], set_code)
        if option:
            options.append(option)
    slot = dict(options=options)
    if count > 1:
        slot['count'] = count
    return slot


GROUP_RE = re.compile(r"^(?:and\s+)?(\d+|one)\s+(?:in any combination of|of the following|of)\s*:$", re.I)


def parse_requirements(cards_text, set_code):
    lines = [l.strip() for l in re.split(r'<br\s*/?>', re.sub(r'<!--.*?-->', '', cards_text, flags=re.S))]
    groups = [dict(slots=[])]
    for raw in lines:
        plain = render(raw).strip("' ")
        if not plain or plain in ('—', '-'):
            continue
        header = GROUP_RE.match(plain)
        if header:
            need = 1 if header.group(1).lower() == 'one' else int(header.group(1))
            group = dict(need=need, slots=[])
            if 'combination' in plain.lower():
                group['mix'] = True  # 아래 카드를 섞어서 N장 (같은 카드를 여러 장 모아도 됨)
            groups.append(group)
            continue
        slot = parse_slot(raw, set_code)
        if 'text' in slot and plain.startswith('('):
            # "(excluding …)"처럼 괄호로 된 줄은 묶음 전체에 붙는 설명입니다.
            note = plain.strip('()')
            groups[-1]['note'] = (groups[-1].get('note', '') + ' ' + note).strip()
            continue
        if 'text' in slot and plain.startswith('available') and groups[-1]['slots'] \
                and 'text' in groups[-1]['slots'][-1]:
            groups[-1]['slots'][-1]['text'] += ' ' + plain
            continue
        groups[-1]['slots'].append(slot)
    return [g for g in groups if g['slots']]


def parse_rewards(text, set_code):
    rewards = []
    for raw in re.split(r'<br\s*/?>', text):
        raw = raw.strip()
        if not raw:
            continue
        for _, _, body in templates(raw, 'TCGPocketItem'):
            positional, named = split_args(body)
            item = positional[1].strip()
            kind = (named.get('type') or 'Icon').strip()
            label = render(positional[2]).strip() if len(positional) > 2 else item
            if kind != 'Icon' and len(positional) <= 2:
                label = f'{item} ({kind.lower()})'
            reward = dict(item=f'{kind}|{item}', label=label)
            num = (named.get('num') or '').replace(',', '').strip()
            if num.isdigit():
                reward['num'] = int(num)
            rewards.append(reward)
        if '{{TCG ID' in raw:
            option = parse_option(raw, set_code)
            m = re.search(r'×\s*(\d+)', raw)
            rewards.append(dict(card=option['cards'][0], label=option['name'], num=int(m.group(1)) if m else 1))
        elif '{{TCGPocketItem' not in raw and render(raw):
            rewards.append(dict(label=render(raw)))
    return rewards


def entries(section):
    """Yield (params, secret) for each themed collection entry outside collapsed tables."""
    collapsed = [(m.start(), m.end()) for m in
                 re.finditer(r'\{\|[^\n]*mw-collapsible[^\n]*\n.*?\n\|\}', section, re.S)]
    secret_at = [m.start() for m in re.finditer(r'\|\s*Secret Missions\s*$', section, re.M)]
    for start, _, body in templates(section, 'TCGPocketCollection/Entry'):
        if any(a <= start < b for a, b in collapsed):
            continue
        _, named = split_args(body)
        # 같은 표(Header … |}) 안에서 "Secret Missions" 행 뒤에 오면 히든 미션입니다.
        table_start = section.rfind('TCGPocketCollection/Header', 0, start)
        yield named, any(table_start < s < start for s in secret_at)


def slug(text):
    return re.sub(r'[^a-z0-9]+', '-', text.lower()).strip('-')


def mission_sections():
    """Yield (code, wikitext section) for each expansion and series-wide collection."""
    for code, _ in SETS:
        wikitext = page(code)['wikitext']
        start = re.search(r'^==\s*Missions\s*==\s*$', wikitext, re.M)
        if not start:
            continue
        end = re.search(r'^==[^=].*$', wikitext[start.end():], re.M)
        yield code, wikitext[start.end(): start.end() + end.start() if end else None]
    if not (CACHE / 'series.json').exists():
        return
    wikitext = json.loads((CACHE / 'series.json').read_text())['wikitext']
    start = re.search(r'^==\s*Themed Collections\s*==\s*$', wikitext, re.M)
    end = re.search(r'^==[^=].*$', wikitext[start.end():], re.M)
    section = wikitext[start.end(): start.end() + end.start() if end else None]
    # 굵은 제목(B Series 등) 바로 뒤의 표 하나가 그 묶음입니다.
    for code, _, heading in SERIES_SETS:
        m = re.search(r"^'{3}" + re.escape(heading) + r"'{3}\s*$", section, re.M)
        if not m:
            continue
        rest = section[m.end():]
        close = re.search(r'^\|\}', rest, re.M)
        yield code, rest[: close.end() if close else None]


def collect_missions():
    missions, ids = [], set()
    for code, section in mission_sections():
        merged = {}
        for named, secret in entries(section):
            title = render(named.get('collection', ''))
            title = TITLE_FIXES.get((code, title), title)
            # 미션 ID는 예전 기록과 맞도록 원래 이름으로 만들고, 화면에는 Bulbapedia 메모를 뺀 이름을 씁니다.
            id_title = title
            title = re.sub(r'\s*\(available since [^)]*\)', '', title, flags=re.I).strip()
            # "C2 Special Mission 1<br>The Beach…"처럼 두 줄로 적힌 이름은 한 줄로 합칩니다.
            special = re.match(r'^[A-Z]\d+[a-z]?\s+(Special Mission \d+)\s*\n\s*(.+)$', title, re.S)
            if special:
                title = f'{special.group(1)}: {special.group(2).strip()}'
                id_title = title
            kind = 'secret' if secret else 'themed'
            rewards = parse_rewards(named.get('reward', ''), code)
            key = (kind, title)
            if key in merged:
                # 같은 목표가 보상을 여러 줄로 나눠 적은 경우 하나로 합칩니다.
                merged[key]['rewards'] += rewards
                continue
            mission_id = f'{code}:{kind}:{slug(id_title)}'
            n = 2
            while mission_id in ids:
                mission_id = f'{code}:{kind}:{slug(id_title)}-{n}'; n += 1
            ids.add(mission_id)
            merged[key] = dict(id=mission_id, set=code, kind=kind, title=title,
                               groups=parse_requirements(named.get('cards', ''), code), rewards=rewards)
            missions.append(merged[key])
    return missions


def referenced_cards(missions):
    refs = []
    for m in missions:
        for g in m['groups']:
            for s in g['slots']:
                for o in s.get('options', []):
                    refs += o['cards']
        refs += [r['card'] for r in m['rewards'] if 'card' in r]
    return list(dict.fromkeys(refs))


def all_cards(cards, missions):
    """Every card of every expansion, then promo cards that missions mention."""
    refs = [f'{code}-{n:03d}' for code, _ in SETS for n in sorted(cards[code])]
    return list(dict.fromkeys(refs + referenced_cards(missions)))


def catalog():
    return {code: card_list(code) for code, _ in SETS}


# ---------------------------------------------------------------- images

def guess_file(name, set_name, number):
    clean = lambda s: re.sub(r"[\s.'’:!?,()]", '', s.replace('♀', 'F').replace('♂', 'M'))
    return f'{clean(name)}{clean(set_name)}{number}.png'


def file_info(titles):
    """Return {File:title: url} for the files that exist."""
    found = {}
    for i in range(0, len(titles), 50):
        data = api(action='query', prop='imageinfo', iiprop='url', titles='|'.join(titles[i:i + 50]))
        normalized = {n['to']: n['from'] for n in data['query'].get('normalized', [])}
        for p in data['query']['pages']:
            if p.get('imageinfo'):
                found[normalized.get(p['title'], p['title'])] = p['imageinfo'][0]['url']
        time.sleep(0.5)
    return found


def upload_path(url):
    m = re.search(r'/media/upload/(\w/\w\w/[^/]+)$', url)
    return urllib.parse.unquote(m.group(1)) if m else None


def images():
    """Find each referenced card's image file on Bulbapedia and download reward icons."""
    set_name = {code: name for code, name in SETS}
    set_name.update({code: name for name, code in PROMOS.items()})
    cards = catalog()
    missions = collect_missions()
    # 카드 표가 없는 프로모 카드는 미션에 적힌 이름을 씁니다.
    for m in missions:
        named = [(r['card'], r['label']) for r in m['rewards'] if 'card' in r]
        named += [(c, o['name']) for g in m['groups'] for sl in g['slots'] for o in sl.get('options', []) for c in o['cards']]
        for ref, name in named:
            code, number = ref.rsplit('-', 1)
            cards.setdefault(code, {}).setdefault(int(number), (name, '', ''))
    known = json.loads(IMAGES.read_text()) if IMAGES.exists() else {}
    todo = [ref for ref in all_cards(cards, missions) if ref not in known]
    print('cards to resolve', len(todo))
    guesses = {}
    for ref in todo:
        code, number = ref.rsplit('-', 1)
        name = cards.get(code, {}).get(int(number), (None,))[0]
        if name and code in set_name:
            guesses[ref] = 'File:' + guess_file(name, set_name[code], int(number))
    found = file_info(sorted(set(guesses.values())))
    for ref, title in guesses.items():
        if title in found:
            known[ref] = upload_path(found[title])
    missing = [ref for ref in todo if ref not in known]
    print('guess missed', len(missing))
    # 이름 규칙이 다른 카드는 카드 문서의 대표 이미지에서 파일 이름을 가져옵니다.
    for i in range(0, len(missing), 50):
        batch = missing[i:i + 50]
        titles = {}
        for ref in batch:
            code, number = ref.rsplit('-', 1)
            name = cards.get(code, {}).get(int(number), (None,))[0]
            if name and code in set_name:
                titles[f'{name} ({set_name[code]} {int(number)})'] = ref
        if not titles:
            continue
        data = api(action='query', prop='pageimages', piprop='original', redirects=1, titles='|'.join(titles))
        redirects = {r['from']: r['to'] for r in data['query'].get('redirects', [])}
        by_title = {p['title']: p for p in data['query']['pages']}
        swaps = {}
        for title, ref in titles.items():
            target = by_title.get(redirects.get(title, title), {})
            source = target.get('original', {}).get('source')
            if not source:
                continue
            path = upload_path(source)
            if title not in redirects:
                known[ref] = path
            else:  # 다른 희귀도 카드: 대표 카드 파일 이름의 번호만 바꿔 확인합니다.
                file = path.split('/')[-1]
                number = int(ref.rsplit('-', 1)[1])
                swaps['File:' + re.sub(r'\d+(\.\w+)$', f'{number}\\1', file)] = (ref, path)
        found = file_info(list(swaps))
        for title, (ref, path) in swaps.items():
            # 따로 올라온 이미지가 없는 재수록 카드는 원래 카드 이미지를 씁니다.
            known[ref] = upload_path(found[title]) if title in found else path
        time.sleep(0.5)
    IMAGES.write_text(json.dumps(known, ensure_ascii=False, indent=0, sort_keys=True))
    unresolved = [ref for ref in all_cards(cards, missions) if ref not in known]
    print('unresolved', len(unresolved), unresolved[:30])

    # 보상 아이콘은 앱에 넣어 둡니다.
    ICONS.mkdir(parents=True, exist_ok=True)
    items = sorted({r['item'] for m in missions for r in m['rewards'] if 'item' in r})
    titles = {f'File:TCGP {item.replace("|", " ", 1)}.png': item for item in items}
    have = {}
    for i in range(0, len(titles), 50):
        batch = list(titles)[i:i + 50]
        data = api(action='query', prop='imageinfo', iiprop='url', iiurlwidth=96, titles='|'.join(batch))
        normalized = {n['to']: n['from'] for n in data['query'].get('normalized', [])}
        for p in data['query']['pages']:
            if p.get('imageinfo'):
                have[titles[normalized.get(p['title'], p['title'])]] = p['imageinfo'][0].get('thumburl') or p['imageinfo'][0]['url']
    for item, url in have.items():
        target = ICONS / f'reward-{icon_slug(item)}.png'
        if target.exists():
            continue
        request = urllib.request.Request(url, headers=AGENT)
        target.write_bytes(urllib.request.urlopen(request, timeout=40).read())
        time.sleep(0.3)
    print('icons', len(have), 'of', len(items), 'missing', [i for i in items if i not in have])


def icon_slug(item):
    return slug(item.replace('|', ' '))


# ---------------------------------------------------------------- output

def build():
    cards = catalog()
    missions = collect_missions()
    files = json.loads(IMAGES.read_text()) if IMAGES.exists() else {}
    dex = {code: set(ids) for code, ids in (json.loads(TCGDEX.read_text()) if TCGDEX.exists() else {}).items()}
    packs = {code: pack_table(code) for code, _ in SETS}
    table = {}
    for ref in all_cards(cards, missions):
        code, number = ref.rsplit('-', 1)
        name, kind, rar = cards.get(code, {}).get(int(number), (None, '', ''))
        entry = dict(name=name or '', rarity=rar, type=kind)
        if ref in files:
            entry['image'] = files[ref]
        if number in dex.get(code, ()):
            entry['tcgdex'] = True
        if code in packs and packs[code][0]:
            entry['packs'] = packs[code][1].get(int(number), [])
        table[ref] = entry
    for m in missions:
        for g in m['groups']:
            for s in g['slots']:
                for o in s.get('options', []):
                    for ref in o['cards']:
                        if not table[ref]['name']:
                            table[ref]['name'] = o['name']
        for r in m['rewards']:
            if 'card' in r and not table[r['card']]['name']:
                table[r['card']]['name'] = r['label']
            if 'item' in r:
                icon = f'reward-{icon_slug(r["item"])}'
                if (ICONS / f'{icon}.png').exists():
                    r['icon'] = icon
                del r['item']
    names = dict([(c, n) for c, n in SETS] + [(c, n) for c, n, _ in SERIES_SETS])
    sets = [dict(code=c, name=names[c]) for c in SET_ORDER if any(m['set'] == c for m in missions)]
    for entry in sets:
        if entry['code'] in packs:
            entry['size'] = set_size(entry['code'])
            if packs[entry['code']][0]:
                entry['packs'] = packs[entry['code']][0]
    revisions = {c: page(c).get('revid') for c, _ in SETS}
    if (CACHE / 'series.json').exists():
        revisions['series'] = json.loads((CACHE / 'series.json').read_text()).get('revid')
    data = dict(source='Bulbapedia (CC BY-NC-SA 2.5)', revisions=revisions, sets=sets, cards=table,
                missions=missions)
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(',', ':')) + '\n')
    counts = {}
    for m in missions:
        counts.setdefault(m['set'], {}).setdefault(m['kind'], 0)
        counts[m['set']][m['kind']] += 1
    for code, c in counts.items():
        print(code, c)
    print('total', len(missions), 'cards', len(table), 'with image', sum('image' in c for c in table.values()),
          'tcgdex', sum('tcgdex' in c for c in table.values()))


if __name__ == '__main__':
    {'download': download, 'images': images, 'tcgdex': tcgdex, 'build': build}[sys.argv[1]]()
