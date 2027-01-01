# How an entry's answer is written

The recorder takes an answer of 1 to 4,096 bytes and reads nothing in it. This page says how three kinds of pick are
written, so that anyone can write one, and anyone can read one from its bytes alone.

| Format | Its id: the Keccak-256 of its name | Who picks |
| --- | --- | --- |
| `ospex.model-pick.v1` | `0xd37a43bb0098318ce8a9e9953542f12204d92068ed297f4527e67d9f6424d3b0` | A model that was asked |
| `ospex.rule-pick.v1` | `0xc1541976500603c1638f0098dabe0ebb8cccfe159dda2e71a2da9ece64e2ca8c` | A fixed rule |
| `ospex.person-pick.v1` | `0x6aac2478405a25d7f23b01c1ea9854723c79af4ed1b1c48da76c6c86fefdd214` | A person |

The id is the Keccak-256 of the name's own bytes: the name in UTF-8, with no quotation marks and no line end. It is what
goes into the recorder as `format`. An answer is one pick: one side, in one market, of one game.

Under these three names the fields, their bounds, their meaning and the way they are written never change. Only this
page's words can be put right. Anything else is a new name, and `check.py` keeps the check of each name for good, so an
old entry stays readable.

[`check.py`](check.py) holds every rule on this page. `python formats/check.py FILE` says which format a file fits, or
the first reason why it fits none. [`vectors/`](vectors) has answers that fit and answers that do not.

## The fields that all three have

Every field is there, unless this page says that it is not. No other field is.

There is no field for a test. The main page names the block from which entries count, and an entry before it is a test.

| Field | Kind | Bounds | What it means |
| --- | --- | --- | --- |
| `author` | Text | `0x` and 40 hex digits in lower case | The address that the entry stands under |
| `format` | Text | One of the three names | The format of this answer |
| `game.id` | Whole number | 1 to 9007199254740991 | The game's id in the games set |
| `game.league` | Text | 1 to 16 lower-case letters and digits, such as `nba` | Its league |
| `game.away`, `game.home` | Text | 1 to 64 characters of printable ASCII, not only spaces | Its two teams |
| `market` | Text | `spread`, `moneyline` or `total` | What the pick is on |
| `side` | Text | `away` or `home`; for a total `over` or `under` | The side that is picked |
| `line` | See below | Below 1,000 either way, at most one decimal place | The market's line, in points or goals |
| `price` | Two whole numbers, by side | -100000 to -100, or 100 to 100000 | The market's price for each side, in American odds |
| `read.block` | Whole number | 1 to 9007199254740991 | The block at which the author read the market |
| `read.time` | Whole number | 1000000000 to 9999999999 | That block's time |
| `read.taken` | Whole number | 1000000000 to 9999999999 | When the source of the line and the prices last took them |
| `units` | Whole number | 1 to 5; always 1 for a model and for a rule | The size of the pick |

* **`author` is the address that the recorder keeps the entry under:** the signer of an `openFor` or a `sealFor`, the
  caller of an `open` or a `seal`, and at a `reveal` the author of the seal.
* A game whose id is above the bound has no entry in these formats. An id is never rounded.
* The bounds of a league and of a team's name are those that the games set itself holds them to.
* **`line` names both sides on a spread:** `{"away":4,"home":-4}` gives the away team four points. The two mirror each
  other: one is the other with its sign turned, or both are 0. On a total it is one number above 0. A moneyline has no
  such field.
* **`price` names both sides:** `{"away":-110,"home":-110}`, or `{"over":103,"under":-121}` for a total.
* The line and the price of the pick are those that stand under its `side`.
* Every time is in whole seconds since 1970, UTC. One with parts of a second is rounded down. No rule refuses a
  `read.taken` that is old, or one that is later than `read.time`. Look at the two.

## What a model adds

| Field | Kind | Bounds | What it means |
| --- | --- | --- | --- |
| `asked.prompt` | Text | 64 hex digits in lower case | The SHA-256 of the prompt's file |
| `asked.record` | Text | 64 hex digits in lower case | The SHA-256 of the public record of the ask |
| `valuation`, `trend`, `consensus`, `news`, `softness` | Whole numbers | 1 to 5 | How likely each of the five is to move the number: 1 no factor, 5 dominant |
| `driver` | Text | One of those five names, or `none` | The one that drove the pick. It is `none` exactly when all five are 1 |
| `expects` | Text | 1 to 40 words, at most 400 characters | What it expects to happen |
| `closeLine` | Number | Bounded as `line` is; above 0 on a total | The line that it expects at the start, for the side that it picked. Not on a moneyline |
| `closePrice` | Whole number | Bounded as `price` is | The price that it expects at the start, for the side that it picked. Only on a moneyline |
| `wins` | Number | 0 to 1, at most four decimal places | Its chance that the pick wins, with refunds left out |
| `beatsClose` | Number | 0 to 1, at most four decimal places | Its chance that the number at the start is worse for its side than the one in this answer |
| `wouldPass` | `true` or `false` | | Whether it would have passed, had it been allowed to |
| `reasons` | Text | 1 to 80 words, at most 800 characters | Why |
| `players` | List | 0 to 6 players | Those whose status it named as mattering most |
| `goalies.away`, `goalies.home` | Text or `null` | A name | Whom it expects in goal, `null` when it did not say. The field `goalies` is there exactly when the league is `nhl` |

Each player has four fields: `team` (`away` or `home`), `name` (a name), `plays` (`true` or `false`: whether it expects
the player to play) and `note` (a text of 1 to 15 words, at most 160 characters). A name is a text of at most 60
characters that is not only spaces.

For `beatsClose`, a number at the start that is the same in line and in price is not worse. How a benchmark holds a pick
against the close is that benchmark's rule, stated by it before the games.

```
{"asked":{"prompt":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","record":"fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"},"author":"0xf02b60da7631b1ed43d7d98220265e1212fb3321","beatsClose":0.5,"closeLine":218,"consensus":1,"driver":"none","expects":"No material movement.","format":"ospex.model-pick.v1","game":{"away":"Harbor City Gulls","home":"Northfield Miners","id":782,"league":"nba"},"line":218,"market":"total","news":1,"players":[],"price":{"over":-108,"under":-112},"read":{"block":99822831,"taken":1798439740,"time":1798439779},"reasons":"The number is \"priced right\". I would have passed: nothing here \\ there moves it.","side":"over","softness":1,"trend":1,"units":1,"valuation":1,"wins":0.5,"wouldPass":true}
```

## What a rule adds

| Field | Kind | Bounds | What it means |
| --- | --- | --- | --- |
| `rule` | Text | At most 64 characters: lower-case letters and digits, in parts with one hyphen between them | The rule's name |
| `rules` | Text | The same | The name and version of the set of rules that it is in |

```
{"author":"0xf02b60da7631b1ed43d7d98220265e1212fb3321","format":"ospex.rule-pick.v1","game":{"away":"Lakeside Otters","home":"Granite Bay Bears","id":783,"league":"nhl"},"market":"moneyline","price":{"away":-122,"home":106},"read":{"block":99822831,"taken":1798439740,"time":1798439779},"rule":"baseline-favorite","rules":"baseline-rules-v1","side":"away","units":1}
```

## What a person adds

| Field | Kind | Bounds | What it means |
| --- | --- | --- | --- |
| `words` | Text or `null` | At most 800 characters, not only spaces | What the person says about the pick, `null` for nothing |

```
{"author":"0xf02b60da7631b1ed43d7d98220265e1212fb3321","format":"ospex.person-pick.v1","game":{"away":"Harbor City Gulls","home":"Northfield Miners","id":782,"league":"nba"},"line":{"away":4,"home":-4},"market":"spread","price":{"away":-110,"home":-110},"read":{"block":99822831,"taken":1798439740,"time":1798439779},"side":"away","units":5,"words":"Both teams played last night, and the away team is deeper."}
```

## How it is written

An answer is one JSON object in UTF-8, of 1 to 4,096 bytes, written as
[RFC 8785](https://www.rfc-editor.org/rfc/rfc8785) says. So each pick has one spelling:

* No space and no line break outside a text, none after the last bracket, and no mark of the byte order at the front.
* The fields of every object stand in the order of their names. A list keeps its own order. No field is there twice.
* **Numbers** have no exponent, no plus, no zero at the front of a whole number and none at the end of the decimal
  places: `4`, `-3.5`, `0.58`. Zero is `0`, never `-0`. The bounds above leave no number that languages write in
  different ways.
* **In a text,** a quotation mark is `\"` and a backslash is `\\`. Every other character stands as itself.

A text's length counts Unicode characters (code points). Its words are what stands between spaces, where a space is
U+0020, U+00A0, U+1680, U+2000 to U+200A, U+202F, U+205F or U+3000.

No text holds a character of this list. It is written out because the classes of Unicode grow with its versions, and an
old answer must read the same in every year. The noncharacters are all 66 that Unicode has, and that set
never changes: RFC 8785 writes I-JSON, and I-JSON has none.

| Characters | What they are |
| --- | --- |
| U+0000 to U+001F | Control characters, the tab and the line breaks among them |
| U+007F to U+009F | Control characters |
| U+00AD | Soft hyphen |
| U+034F | Combining grapheme joiner |
| U+0600 to U+0605 | Arabic number signs |
| U+061C | Arabic letter mark |
| U+06DD | Arabic end of ayah |
| U+070F | Syriac abbreviation mark |
| U+0890 to U+0891 | Arabic pound and piastre marks |
| U+08E2 | Arabic disputed end of ayah |
| U+115F to U+1160 | Hangul fillers |
| U+17B4 to U+17B5 | Khmer inherent vowels |
| U+180B to U+180F | Mongolian selectors and vowel separator |
| U+200B to U+200F | Zero-width characters and direction marks |
| U+2028 to U+2029 | Line and paragraph separators |
| U+202A to U+202E | Marks that turn the direction |
| U+2060 to U+206F | Invisible operators and direction marks |
| U+3164 | Hangul filler |
| U+D800 to U+DFFF | Halves of surrogate pairs |
| U+FDD0 to U+FDEF | Noncharacters |
| U+FE00 to U+FE0F | Variation selectors |
| U+FEFF | Mark of the byte order |
| U+FFA0 | Half-width Hangul filler |
| U+FFF0 to U+FFFB | Unassigned, and annotation marks |
| U+FFFE to U+FFFF | Noncharacters |
| U+110BD | Kaithi number sign |
| U+110CD | Kaithi number sign above |
| U+13430 to U+1343F | Egyptian hieroglyph joiners |
| U+1BCA0 to U+1BCA3 | Shorthand format controls |
| U+1D173 to U+1D17A | Musical format controls |
| U+1FFFE to U+1FFFF | Noncharacters |
| U+2FFFE to U+2FFFF | Noncharacters |
| U+3FFFE to U+3FFFF | Noncharacters |
| U+4FFFE to U+4FFFF | Noncharacters |
| U+5FFFE to U+5FFFF | Noncharacters |
| U+6FFFE to U+6FFFF | Noncharacters |
| U+7FFFE to U+7FFFF | Noncharacters |
| U+8FFFE to U+8FFFF | Noncharacters |
| U+9FFFE to U+9FFFF | Noncharacters |
| U+AFFFE to U+AFFFF | Noncharacters |
| U+BFFFE to U+BFFFF | Noncharacters |
| U+CFFFE to U+CFFFF | Noncharacters |
| U+DFFFE to U+DFFFF | Noncharacters |
| U+E0000 to U+E0FFF | Tags and more variation selectors |
| U+EFFFE to U+EFFFF | Noncharacters |
| U+FFFFE to U+FFFFF | Noncharacters |
| U+10FFFE to U+10FFFF | Noncharacters |

Some emoji are written with a joiner or a variation selector. Those are refused, and the plain ones are not.

## How to read one

Take the answer's bytes from the recorder's event as the log gives them. For a sealed entry that is the event of its
reveal; until then there is nothing to read. Then, in this order, and stop at the first that fails:

| | Hold | If it fails, show |
| --- | --- | --- |
| 1 | The event's `format` is one of the three ids | An entry of a format that is not on this page |
| 2 | The bytes: 1 to 4,096, no mark of the byte order, UTF-8 | Not of this format |
| 3 | The JSON: one object, no field twice, the fields in order, each number in its one spelling | Not of this format |
| 4 | The fields: each one that belongs there, no other, each within its bounds | Not of this format |
| 5 | Write the answer out again from what you read: the same bytes | Not of this format |
| 6 | The answer's `format` is the name whose id the event has | Not of this format |
| 7 | The answer's `author` is the event's author, compared as addresses: upper and lower case are alike | Does not fit its author |
| 8 | The answer's `game.id` is the event's game, as a whole number that is never rounded, and its league and teams are those that the games set has for it | Does not fit its game |

`check.py` does 2 to 5. The other three need the event and the chain.

* **What fails is shown as what it is,** with its reason and its bytes. It is never put right, and never left out.
* **What does not fit its author or its game is not graded.** A copy that another key sent fails at 7.
* **The event governs.** The author, the game and the start are the chain's.
* **The fields govern.** Where the words of a text say something else than the fields, the pick is what the fields say.
* **Show each text plain:** no markup, and no links made of it. Set each one apart from what stands beside it, so that
  letters that run from right to left cannot reorder the page around them.
* **Every entry stands.** An author's second entry for one market of one game is one more entry. Never pick one of them
  after the result. Which entries a benchmark counts is that benchmark's rule, stated by it before the games, and not
  this page's.

## What it cannot show

* **That the price could be had.** The line and the prices are what the author says that the market showed. The answer
  has the times, so that you can hold them against another history of the market.
* **Who or what made the pick.** An answer in the model's format shows that its author says that a model was asked. The
  two hashes in `asked` tie it to a prompt and to a record of the ask, once you have those files.
* **That a pick is its author's own work.** The same bytes under another key fail at 7. The same pick, written out again
  by another author, passes.
* **That a file behind a hash can still be had,** or may be published. A hash shows neither.
* **That a text is true,** or free of letters that only look like others.

What the recorder itself proves, and does not, is on
[the main page](../README.md#what-an-entry-proves-and-what-it-does-not).

An answer can never be changed or removed once it is recorded. Before you send one, read its exact bytes: nothing
private, and no key or password, belongs in a text.

## The vectors

[`vectors/vectors.json`](vectors/vectors.json) lists them. Each good one is a file of the exact bytes, with its format,
its length, its SHA-256 and its Keccak-256. Each refused one has the reason that `check.py` gives.

`python formats/check.py`, with no file named, holds all of them against its rules, and with them the three examples,
the three ids and the list of characters on this page. It does not work out a Keccak-256: Python's own library has none,
and its `sha3_256` is another hash. [`test/FormatVectors.t.sol`](../test/FormatVectors.t.sol) holds those.

Every team, player and word in them is made up. The author's address is the one that [the main page](../README.md)
publishes for its tests, so never use its key for anything.
