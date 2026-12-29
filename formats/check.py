"""Says of an entry which format of this folder's page it fits, or the first reason why it fits none.

    python formats/check.py            holds the page, its names and every vector against this check
    python formats/check.py FILE ...   says it of each file

It needs Python 3.8 or later and nothing else. It ends with 0 when all is well and with 1 when something is not.
"""

import codecs
import hashlib
import json
import re
import sys
from decimal import Decimal
from pathlib import Path

FOLDER = Path(__file__).resolve().parent
PAGE = FOLDER / 'README.md'
PAGE_IN_THE_REPO = 'formats/README.md'
NAMES = FOLDER / 'names.json'
VECTORS = FOLDER / 'vectors'

MODEL = 'ospex.model-pick.v1'
RULE = 'ospex.rule-pick.v1'
PERSON = 'ospex.person-pick.v1'
FORMATS = (MODEL, RULE, PERSON)

MOST_BYTES = 4096
LARGEST_WHOLE = 2**53 - 1
FIRST_TIME = 1_000_000_000
LAST_TIME = 9_999_999_999
POINTS_BOUND = 1000
LINE_PLACES = 1
LOWEST_PRICE = 100
HIGHEST_PRICE = 100_000
CHANCE_PLACES = 4
MOST_UNITS = 5
LOWEST_RATING = 1
HIGHEST_RATING = 5
MOST_PLAYERS = 6
TEAM_LENGTH = 64
RULE_LENGTH = 64
NAME_LENGTH = 60
NOTE_LENGTH = 160
NOTE_WORDS = 15
EXPECTS_LENGTH = 400
EXPECTS_WORDS = 40
REASONS_LENGTH = 800
REASONS_WORDS = 80
WORDS_LENGTH = 800

TEAMS = ('away', 'home')
SIDES = {'moneyline': TEAMS, 'spread': TEAMS, 'total': ('over', 'under')}
HOCKEY = 'nhl'
RATINGS = ('valuation', 'trend', 'consensus', 'news', 'softness')
NO_DRIVER = 'none'

# The first and the last of each row of characters that no text holds. The page has the same rows, with their names.
HALF_PAIRS = (0xD800, 0xDFFF)
HIDDEN = (
    (0x0000, 0x001F),
    (0x007F, 0x009F),
    (0x00AD, 0x00AD),
    (0x034F, 0x034F),
    (0x0600, 0x0605),
    (0x061C, 0x061C),
    (0x06DD, 0x06DD),
    (0x070F, 0x070F),
    (0x0890, 0x0891),
    (0x08E2, 0x08E2),
    (0x115F, 0x1160),
    (0x17B4, 0x17B5),
    (0x180B, 0x180F),
    (0x200B, 0x200F),
    (0x2028, 0x2029),
    (0x202A, 0x202E),
    (0x2060, 0x206F),
    (0x3164, 0x3164),
    HALF_PAIRS,
    (0xFE00, 0xFE0F),
    (0xFEFF, 0xFEFF),
    (0xFFA0, 0xFFA0),
    (0xFFF0, 0xFFFB),
    (0x110BD, 0x110BD),
    (0x110CD, 0x110CD),
    (0x13430, 0x1343F),
    (0x1BCA0, 0x1BCA3),
    (0x1D173, 0x1D17A),
    (0xE0000, 0xE0FFF),
)

# The noncharacters, all that Unicode has. RFC 8785 writes I-JSON, and I-JSON has none in a text.
NONCHARACTERS = (
    (0xFDD0, 0xFDEF),
    (0xFFFE, 0xFFFF),
    (0x1FFFE, 0x1FFFF),
    (0x2FFFE, 0x2FFFF),
    (0x3FFFE, 0x3FFFF),
    (0x4FFFE, 0x4FFFF),
    (0x5FFFE, 0x5FFFF),
    (0x6FFFE, 0x6FFFF),
    (0x7FFFE, 0x7FFFF),
    (0x8FFFE, 0x8FFFF),
    (0x9FFFE, 0x9FFFF),
    (0xAFFFE, 0xAFFFF),
    (0xBFFFE, 0xBFFFF),
    (0xCFFFE, 0xCFFFF),
    (0xDFFFE, 0xDFFFF),
    (0xEFFFE, 0xEFFFF),
    (0xFFFFE, 0xFFFFF),
    (0x10FFFE, 0x10FFFF),
)

# What stands between two words, once no hidden character is left.
SPACE = re.compile('[\u0020\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]')

# The one way to write a number: no exponent, no plus, no zero that says nothing. A minus zero fits it and is refused.
NUMBER = re.compile(r'-?(0|[1-9][0-9]*)(\.[0-9]*[1-9])?')
MINUS_ZERO = '-0'

ADDRESS = re.compile(r'0x[0-9a-f]{40}')
SHA256 = re.compile(r'[0-9a-f]{64}')
COMMIT = re.compile(r'[0-9a-f]{40}')
LEAGUE = re.compile(r'[a-z0-9]{1,16}')
PRINTABLE = re.compile(r'[ -~]*')
RULE_NAME = re.compile(r'[a-z0-9]+(-[a-z0-9]+)*')
JSON_TEXT = re.compile(r'"(?:[^"\\]|\\.)*"')

PAGE_ROW = re.compile(r'^\| (U\+[0-9A-F]+)(?: to (U\+[0-9A-F]+))? \|', re.MULTILINE)
PAGE_EXAMPLE = re.compile(r'^\{.*\}$', re.MULTILINE)


# Why an entry fits no format: its message is the reason.
class Refused(Exception):
    pass


# The fields of an entry, from its bytes, when it fits the format that it names. Its numbers are decimals.
def read_entry(data):
    entry = parsed(text_of(data))
    if not isinstance(entry, dict):
        raise Refused('it is not an object')
    fits_form(entry)
    if written(entry) != data:
        raise Refused(why_written_otherwise(data.decode('utf-8')))
    return entry


def text_of(data):
    if not data:
        raise Refused('it has no bytes')
    if len(data) > MOST_BYTES:
        raise Refused(f'it has more than {MOST_BYTES:,} bytes')
    if data.startswith(codecs.BOM_UTF8):
        raise Refused('it begins with a mark of the byte order')
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        raise Refused('it is not UTF-8') from None


def parsed(text):
    try:
        return json.loads(
            text, object_pairs_hook=in_order, parse_int=number, parse_float=number, parse_constant=no_number
        )
    except (ValueError, RecursionError):
        raise Refused('it is not JSON') from None


def in_order(pairs):
    names = [name for name, _ in pairs]
    if len(set(names)) < len(names):
        raise Refused('a field is there twice')
    if names != sorted(names):
        raise Refused('its fields are in another order')
    return dict(pairs)


def number(spelling):
    if spelling == MINUS_ZERO or NUMBER.fullmatch(spelling) is None:
        raise Refused('a number is written another way')
    return Decimal(spelling)


def no_number(_):
    raise Refused('it is not JSON')


def fits_form(entry):
    one_of(FORMATS)('format', entry.get('format'))
    one_of(SIDES)('market', entry.get('market'))
    game = entry.get('game')
    league = game.get('league') if isinstance(game, dict) else None
    league_name('game.league', league)
    form = shared_form(entry['market'])
    if entry['format'] == MODEL:
        form.update(model_form(entry['market'], league))
    if entry['format'] == RULE:
        form.update({'rule': rule_name, 'rules': rule_name, 'units': one_unit})
    if entry['format'] == PERSON:
        form.update({'units': whole(1, MOST_UNITS), 'words': or_null(text(WORDS_LENGTH))})
    has_fields(form)('', entry)
    if entry['format'] == MODEL:
        driver_fits(entry)


def shared_form(market):
    line = {'spread': spread_line, 'total': total_line}
    count = whole(1, LARGEST_WHOLE)
    seconds = whole(FIRST_TIME, LAST_TIME)
    return {
        'author': matches(ADDRESS, '0x and 40 hex digits in lower case'),
        'format': one_of(FORMATS),
        'game': has_fields({'away': team_name, 'home': team_name, 'id': count, 'league': league_name}),
        'market': one_of(SIDES),
        'price': has_fields({side: price for side in SIDES[market]}),
        'read': has_fields({'block': count, 'taken': seconds, 'time': seconds}),
        'side': one_of(SIDES[market]),
        **({'line': line[market]} if market in line else {}),
    }


def model_form(market, league):
    close = {'moneyline': {'closePrice': price}, 'spread': {'closeLine': points}, 'total': {'closeLine': total_line}}
    goalie = or_null(text(NAME_LENGTH))
    return {
        'asked': has_fields({'prompt': sha256, 'record': sha256}),
        **{rating: whole(LOWEST_RATING, HIGHEST_RATING) for rating in RATINGS},
        'driver': one_of((*RATINGS, NO_DRIVER)),
        'expects': text(EXPECTS_LENGTH, EXPECTS_WORDS),
        'reasons': text(REASONS_LENGTH, REASONS_WORDS),
        **close[market],
        'wins': chance,
        'beatsClose': chance,
        'wouldPass': yes_or_no,
        'players': players,
        'units': one_unit,
        **({'goalies': has_fields({team: goalie for team in TEAMS})} if league == HOCKEY else {}),
    }


def has_fields(form):
    def check(place, value):
        if not isinstance(value, dict):
            raise Refused(f'{place}: it is not an object')
        inside = f'{place}.' if place else ''
        for name in form:
            if name not in value:
                raise Refused(f'{inside}{name}: it is missing')
        for name in value:
            if name not in form:
                raise Refused(f'{inside}{ascii(name)[1:-1]}: this entry has no such field')
        for name, fits in form.items():
            fits(f'{inside}{name}', value[name])

    return check


def one_of(names):
    def check(place, value):
        if not isinstance(value, str) or value not in names:
            raise Refused(f'{place}: it is not one of {", ".join(names)}')

    return check


def matches(form, words):
    def check(place, value):
        if not isinstance(value, str) or form.fullmatch(value) is None:
            raise Refused(f'{place}: it is not {words}')

    return check


sha256 = matches(SHA256, '64 hex digits in lower case')
league_name = matches(LEAGUE, '1 to 16 lower-case letters and digits')


def rule_name(place, value):
    matches(RULE_NAME, 'a name of lower-case letters, digits and single hyphens')(place, value)
    if len(value) > RULE_LENGTH:
        raise Refused(f'{place}: it has more than {RULE_LENGTH} characters')


def team_name(place, value):
    matches(PRINTABLE, 'printable ASCII')(place, value)
    text(TEAM_LENGTH)(place, value)


def or_null(fits):
    def check(place, value):
        if value is not None:
            fits(place, value)

    return check


def yes_or_no(place, value):
    if not isinstance(value, bool):
        raise Refused(f'{place}: it is not true or false')


def is_number(value, most_places):
    return isinstance(value, Decimal) and -value.as_tuple().exponent <= most_places


def whole(least, most):
    def check(place, value):
        if not is_number(value, 0) or not least <= value <= most:
            raise Refused(f'{place}: it is not a whole number from {least} to {most}')

    return check


def one_unit(place, value):
    if not is_number(value, 0) or value != 1:
        raise Refused(f'{place}: it is not 1')


def price(place, value):
    if not is_number(value, 0) or not LOWEST_PRICE <= abs(value) <= HIGHEST_PRICE:
        raise Refused(f'{place}: it is not a whole number from {LOWEST_PRICE} to {HIGHEST_PRICE}, plus or minus')


def points(place, value):
    if not is_number(value, LINE_PLACES) or abs(value) >= POINTS_BOUND:
        bounds = f'below {POINTS_BOUND} either way with at most {LINE_PLACES} decimal place'
        raise Refused(f'{place}: it is not a number {bounds}')


def total_line(place, value):
    points(place, value)
    if value <= 0:
        raise Refused(f'{place}: it is not above 0')


def spread_line(place, value):
    has_fields({team: points for team in TEAMS})(place, value)
    if value['away'] != -value['home']:
        raise Refused(f'{place}: its two sides do not mirror each other')


def chance(place, value):
    if not is_number(value, CHANCE_PLACES) or not 0 <= value <= 1:
        raise Refused(f'{place}: it is not a number from 0 to 1 with at most {CHANCE_PLACES} decimal places')


def text(most, most_words=None):
    def check(place, value):
        if not isinstance(value, str):
            raise Refused(f'{place}: it is not a text')
        for character in value:
            is_shown(place, ord(character))
        words = [word for word in SPACE.split(value) if word]
        if not words:
            raise Refused(f'{place}: it has no word')
        if len(value) > most:
            raise Refused(f'{place}: it has more than {most} characters')
        if most_words is not None and len(words) > most_words:
            raise Refused(f'{place}: it has more than {most_words} words')

    return check


def is_shown(place, code):
    if HALF_PAIRS[0] <= code <= HALF_PAIRS[1]:
        raise Refused(f'{place}: it holds half of a surrogate pair')
    if is_in(HIDDEN, code):
        raise Refused(f'{place}: it holds the hidden character U+{code:04X}')
    if is_in(NONCHARACTERS, code):
        raise Refused(f'{place}: it holds the noncharacter U+{code:04X}')


def is_in(rows, code):
    return any(first <= code <= last for first, last in rows)


def players(place, value):
    if not isinstance(value, list):
        raise Refused(f'{place}: it is not a list')
    if len(value) > MOST_PLAYERS:
        raise Refused(f'{place}: it has more than {MOST_PLAYERS} players')
    note = text(NOTE_LENGTH, NOTE_WORDS)
    player = has_fields({'name': text(NAME_LENGTH), 'note': note, 'plays': yes_or_no, 'team': one_of(TEAMS)})
    for index, each in enumerate(value):
        player(f'{place}.{index}', each)


def driver_fits(entry):
    nothing_moves = all(entry[rating] == LOWEST_RATING for rating in RATINGS)
    if (entry['driver'] == NO_DRIVER) != nothing_moves:
        raise Refused(f'driver: it is {NO_DRIVER} exactly when every rating is {LOWEST_RATING}')


# The bytes of an entry that fits its form: what RFC 8785 gives for it.
def written(entry):
    return spelled(entry).encode('utf-8')


def spelled(value):
    if isinstance(value, dict):
        return '{' + ','.join(f'{spelled(name)}:{spelled(value[name])}' for name in sorted(value)) + '}'
    if isinstance(value, list):
        return '[' + ','.join(spelled(each) for each in value) + ']'
    if isinstance(value, Decimal):
        return str(value)
    return json.dumps(value, ensure_ascii=False)


def why_written_otherwise(text):
    if any(character.isspace() for character in JSON_TEXT.sub('', text)):
        return 'a space or a line end stands outside its texts'
    return 'a character is escaped that needs no escape'


# The format that an entry fits and no reason, or no format and the first reason.
def verdict(data):
    try:
        return read_entry(data)['format'], None
    except Refused as refused:
        return None, str(refused)


# The first reason why a row of names.json is not one for the format with this id, or none.
def row_fault(identifier, row):
    form = {
        'id': one_of((identifier,)),
        'commit': matches(COMMIT, '40 hex digits in lower case'),
        'page': one_of((PAGE_IN_THE_REPO,)),
        'sha256': sha256,
    }
    try:
        has_fields(form)('its row', row)
    except Refused as refused:
        return str(refused)
    return None


# Every way in which the page, its names, the list of vectors and their files do not hold with this check, and what
# was held.
def check_vectors():
    page = PAGE.read_text('utf-8')
    named = json.loads(NAMES.read_text('utf-8'))
    listed = json.loads((VECTORS / 'vectors.json').read_text('utf-8'))
    faults = []

    def expect(what, found, expected):
        if found != expected:
            faults.append(f'{what}: found {ascii(found)}, expected {ascii(expected)}')

    texts = set()
    for vector in listed['good']:
        data = (VECTORS / 'good' / vector['file']).read_bytes()
        texts.add(data.decode('utf-8'))
        expect(vector['file'], verdict(data), (vector['format'], None))
        expect(f'{vector["file"]}, its length', len(data), vector['bytes'])
        expect(f'{vector["file"]}, its SHA-256', hashlib.sha256(data).hexdigest(), vector['sha256'])
    for vector in listed['refused']:
        expect(vector['file'], verdict((VECTORS / 'refused' / vector['file']).read_bytes()), (None, vector['reason']))
    for kind in ('good', 'refused'):
        files = sorted(path.name for path in (VECTORS / kind).iterdir())
        expect(f'the files in {kind}', files, sorted(vector['file'] for vector in listed[kind]))

    expect('the formats in the list', sorted(listed['formats']), sorted(FORMATS))
    expect('the formats in names.json', sorted(named), sorted(FORMATS))
    for name, identifier in listed['formats'].items():
        expect(f'{name} with its id on the page', f'| `{name}` | `{identifier}` |' in page, True)
        expect(f'{name} in names.json', row_fault(identifier, named.get(name)), None)
    rows = [tuple(int(code[2:], 16) for code in (first, last or first)) for first, last in PAGE_ROW.findall(page)]
    expect('the refused characters on the page', rows, sorted(HIDDEN + NONCHARACTERS))
    examples = PAGE_EXAMPLE.findall(page)
    shown = sorted(json.loads(each)['format'] for each in examples)
    expect('the formats of the examples on the page', shown, sorted(FORMATS))
    expect('the examples on the page that are no good vector', [each for each in examples if each not in texts], [])
    counts = f'{len(named)} names, {len(listed["good"])} good vectors and {len(listed["refused"])} refused ones'
    return faults, counts


def main(files):
    if files:
        reasons = []
        for file in files:
            fitted, reason = verdict(Path(file).read_bytes())
            reasons.append(reason)
            print(f'{file}: {reason or f"it fits {fitted}"}')
        return 1 if any(reasons) else 0
    faults, counts = check_vectors()
    for fault in faults:
        print(fault)
    print(f'{counts}: {"all hold" if not faults else f"{len(faults)} faults"}')
    return 1 if faults else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
