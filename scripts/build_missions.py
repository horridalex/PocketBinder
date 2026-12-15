"""Build App/Resources/missions.json from Bulbapedia's TCG Pocket expansion pages.

Usage:
    python3 scripts/build_missions.py download   # fetch wikitext into .missions-cache/
    python3 scripts/build_missions.py build      # parse cache and write App/Resources/missions.json

Each expansion page lists its missions in the "Missions" section:
- Themed Collections, with secret (hidden) ones after a "Secret Missions" row
- Deck Missions: two missions for each deck listed for the expansion
Dex Missions were removed from the game on April 28, 2026 and are skipped, as are the automatic
card-count rewards that replaced them and tables collapsed by default (removed missions).
"""
import json, re, sys, time, urllib.parse, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / '.missions-cache'
OUT = ROOT / 'App' / 'Resources' / 'missions.json'

SETS = [
    ('A1', 'Genetic Apex'), ('A1a', 'Mythical Island'), ('A2', 'Space-Time Smackdown'),
    ('A2a', 'Triumphant Light'), ('A2b', 'Shining Revelry'), ('A3', 'Celestial Guardians'),
    ('A3a', 'Extradimensional Crisis'), ('A3b', 'Eevee Grove'), ('A4', 'Wisdom of Sea and Sky'),
    ('A4a', 'Secluded Springs'), ('A4b', 'Deluxe Pack: ex'), ('B1', 'Mega Rising'),
    ('B1a', 'Crimson Blaze'), ('B2', 'Fantastical Parade'), ('B2a', 'Paldean Wonders'),
    ('B2b', 'Mega Shine'), ('B3', 'Pulsing Aura'), ('B3a', 'Paradox Drive'),
    ('B3b', 'Everyday Wonders'), ('B4', 'Ruler of the Skies'), ('B4a', "Team Rocket's Ambition"),
    ('B4b', 'Deluxe Pack: Mega'), ('C1', 'Dual Fusion'), ('SP1', 'First Partners'),
]

RARITY = {'Diamond': '◇', 'Star': '☆', 'Crown': '♛', 'Shiny': '✦'}


def download():
    CACHE.mkdir(exist_ok=True)
    for code, name in SETS:
        query = urllib.parse.urlencode(dict(action='parse', page=f'{name} (TCG Pocket)', prop='wikitext|revid',
                                            format='json', formatversion=2, redirects=1))
        request = urllib.request.Request('https://bulbapedia.bulbagarden.net/w/api.php?' + query,
                                         headers={'User-Agent': 'PocketBinderMissionList/1.0'})
        data = json.load(urllib.request.urlopen(request, timeout=30))['parse']
        (CACHE / f'{code}.json').write_text(json.dumps(data, ensure_ascii=False))
        print(code, data['title'], data.get('revid'))
        time.sleep(1)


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
    positional = [a for a in args if not re.match(r'^\s*\w+\s*=', a)]
    named = dict(re.match(r'^\s*(\w+)\s*=(.*)$', a, re.S).groups() for a in args if re.match(r'^\s*\w+\s*=', a))
    return positional, named


def render_template(body):
    positional, named = split_args(body)
    name = positional[0].strip()
    args = [render(a).strip() for a in positional[1:]]
    if name == 'TCG ID':
        return args[1] if len(args) > 1 else ''
    if name == 'TCGPocketItem':
        label = args[1] if len(args) > 1 else args[0]
        if 'type' in named and len(args) < 2:
            label += f" ({render(named['type']).strip().lower()})"
        num = named.get('num')
        return label + (f' ×{num.strip()}' if num else '')
    if name == 'Rar/TCGP':
        symbol = RARITY.get(args[0], args[0])
        return symbol * int(args[1]) if len(args) > 1 and args[1].isdigit() else symbol
    if name in ('ct', 'TCG Icon', 'type', 'tc'):
        return args[0] if args else ''
    if name == 'e':
        return ''
    if name in ('DL', 'pkmn', 'p', 'tcg', 'TCG', 'OBP', 'm', 'a', 'i'):
        return args[-1] if args else ''
    return args[-1] if args else ''


def render(text):
    text = re.sub(r'<!--.*?-->', '', text, flags=re.S)
    # 안쪽 템플릿부터 풀어 냅니다.
    while True:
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


def entries(section):
    """Yield (template, params, secret) for each mission entry outside collapsed tables."""
    collapsed = []
    for m in re.finditer(r'\{\|[^\n]*mw-collapsible[^\n]*\n.*?\n\|\}', section, re.S):
        collapsed.append((m.start(), m.end()))
    secret_at = [m.start() for m in re.finditer(r'\|\s*Secret Missions\s*$', section, re.M)]
    for m in re.finditer(r'\{\{(TCGPocketCollection/Entry|TCGPocketMission/Entry)', section):
        start = m.start()
        if any(a <= start < b for a, b in collapsed):
            continue
        depth, i = 0, start
        while i < len(section):
            if section.startswith('{{', i): depth += 1; i += 2; continue
            if section.startswith('}}', i):
                depth -= 1; i += 2
                if depth == 0: break
                continue
            i += 1
        body = section[start + 2:i - 2]
        _, named = split_args(body)
        # 같은 표(Header … |}) 안에서 "Secret Missions" 행 뒤에 오면 히든 미션입니다.
        table_start = section.rfind('TCGPocketCollection/Header', 0, start)
        secret = any(table_start < s < start for s in secret_at)
        yield m.group(1), named, secret


def deck_missions(code, section, ids):
    """Expand the generic deck mission rows into one mission per listed deck."""
    deck = re.search(r'^===\s*Deck Missions\s*===\s*$(.*?)(?=^===|\Z)', section, re.M | re.S)
    if not deck:
        return []
    body = deck.group(1)
    templates = []
    for m in re.finditer(r'\{\{TCGPocketMission/Entry\|(.*?)\}\}\s*$', body, re.M):
        _, named = split_args(m.group(1))
        templates.append((render(named.get('mission', '')), render(named.get('reward', ''))))
    decks = []
    for m in re.finditer(r'\{\{TCGPocketExpansionDeck/Entry\|\{\{OBP\|([^|}]+)', body):
        name = m.group(1).strip()
        if name not in decks:
            decks.append(name)
    result = []
    for name in decks:
        for template, reward in templates:
            title = template.replace('[deck name]', name)
            mission_id = f'{code}:deck:{slug(title)}'
            if mission_id in ids:
                continue
            ids.add(mission_id)
            result.append(dict(id=mission_id, set=code, kind='deck', title=title, cards='',
                               reward=reward.replace('[deck name]', name)))
    return result


def slug(text):
    return re.sub(r'[^a-z0-9]+', '-', text.lower()).strip('-')


def build():
    missions, ids = [], set()
    for code, name in SETS:
        page = json.loads((CACHE / f'{code}.json').read_text())
        wikitext = page['wikitext']
        start = re.search(r'^==\s*Missions\s*==\s*$', wikitext, re.M)
        if not start:
            continue
        end = re.search(r'^==[^=].*$', wikitext[start.end():], re.M)
        section = wikitext[start.end(): start.end() + end.start() if end else None]
        merged = {}
        for template, named, secret in entries(section):
            if template != 'TCGPocketCollection/Entry':
                continue
            title = render(named.get('collection', ''))
            kind = 'secret' if secret else 'themed'
            cards = render(named.get('cards', ''))
            reward = render(named.get('reward', ''))
            key = (kind, title)
            if key in merged:
                # 같은 목표가 보상을 여러 줄로 나눠 적은 경우 하나로 합칩니다.
                merged[key]['reward'] += '\n' + reward
                continue
            mission_id = f'{code}:{kind}:{slug(title)}'
            n = 2
            while mission_id in ids:
                mission_id = f'{code}:{kind}:{slug(title)}-{n}'; n += 1
            ids.add(mission_id)
            merged[key] = dict(id=mission_id, set=code, kind=kind, title=title, cards=cards, reward=reward)
            missions.append(merged[key])
        missions.extend(deck_missions(code, section, ids))
    sets = [dict(code=c, name=n) for c, n in SETS if any(m['set'] == c for m in missions)]
    revisions = {c: json.loads((CACHE / f'{c}.json').read_text()).get('revid') for c, _ in SETS}
    data = dict(source='Bulbapedia (CC BY-NC-SA 2.5)', revisions=revisions, sets=sets, missions=missions)
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=1) + '\n')
    counts = {}
    for m in missions:
        counts.setdefault(m['set'], {}).setdefault(m['kind'], 0)
        counts[m['set']][m['kind']] += 1
    for code, c in counts.items():
        print(code, c)
    print('total', len(missions))


if __name__ == '__main__':
    {'download': download, 'build': build}[sys.argv[1]]()
