# The Ospex recorder

A small contract that writes a pick on a game to the chain before the game starts, under the address that sent it or
signed it. Anyone can use it. There is no money in it: it takes no bet, no fee and no token.

It is on Polygon as a candidate since January 1, 2027, at `0xDc27b8506FBDef5722611711aD619a622606c1EE`. It was made in
block `100086254` from commit `5b0a193ba878558c3bb3516ec407c74004d51d7e` of this repo, for the Ospex games set at
`0x1b424d0dDB5C4aa4551845898093ae8D58052fD3`.

A candidate is a recorder in its first seven days of use on real games. The entries of those days are tests, and we
count none of them. If no fault is found that needs other code, this contract is the recorder from then on, and this
page will name the block from which entries count. If one is found, a new contract takes its place at another address,
and its seven days start again. The old one stays on the chain with every entry in it, and this page keeps its address.

## The calls

| Call | What it does | When |
| --- | --- | --- |
| `open(gameId, format, answer)` | Records an answer that everyone can read at once. Returns its commitment. | Before the start |
| `seal(gameId, format, commitment)` | Records a commitment, without showing an answer. It does not say that there is one. | Before the start |
| `openFor(author, gameId, format, answer, expiry, signature)` | `open` for an author who signed it. | Before the start and the expiry |
| `sealFor(author, gameId, format, commitment, expiry, signature)` | `seal` for an author who signed it. | Before the start and the expiry |
| `reveal(author, gameId, format, answer, salt)` | Opens a sealed entry, once. | At the start or any time after |

* `gameId` is a game's id in the Ospex games set, a contract on the same chain. A new entry is taken only while that
  contract says that the game is verified and its start is still ahead. The recorder keeps that start with the entry.
* `format` is an identifier of your choice, 32 bytes and not zero, that tells a reader how the answer is written.
  [`formats/`](formats/README.md) has three, for a pick by a model, by a fixed rule and by a person.
  [`formats/names.json`](formats/names.json) has a row for each of the three, under its name:
  * `id` is the identifier, the Keccak-256 of the name.
  * `commit` is the merge that brought the format's page into `main`, and `page` is the page's path at that commit.
  * `sha256` is the SHA-256 of the page's bytes at that commit. In a clone with the whole history,
    `git show <commit>:<page> | sha256sum` prints it. That does not show that this commit brought the page in.
  * A row never changes, even when the page's words are put right later. The page as it stands today can then have
    another hash than the one in its row. A new name gets a row of its own.
  * The check that runs on GitHub holds the names and each row's `id` and `page`, but only the form of `commit` and
    `sha256`. It fetches the newest commit alone, so it cannot hold those two against each other.
* `answer` is 1 to 4,096 bytes, text or not. The recorder does not read them.
* The same entry twice is refused. Any number of different ones is not, on the same game too.
* **Who pays:** the sender pays the network's fee. With `open` and `seal` that is the author. With the other three it
  can be anyone, and the entry is the author's all the same.
* Whoever holds a signed entry can send it, once, at any time before its expiry and before the start, or not send it.
  Nobody can change it, and there is no way to take it back.
* An open entry that is signed can be read by whoever carries it, before it is recorded. If it must stay hidden, seal it.
* A sealed entry can be opened by anyone who holds its answer and its salt.

Each of these five calls that succeeds sends one event, `Recorded`, with the author, the game, the format, the
commitment, the action (0 open, 1 seal, 2 reveal), the saved start, the answer and the salt. The answer is kept in that
event and nowhere else. Take its bytes as the log gives them and hash those, before you read them as text.

A call that the recorder's own checks refuse has a name, and the names are in
[`src/IOspexRecorder.sol`](src/IOspexRecorder.sol). These endings have none: a games set's answer that cannot be read as
its number, a call that carries value, and a call that is no function of the recorder or whose data does not fit it.

Four reads: `getRecord(author, gameId, format, commitment)` gives an entry's saved start and its state (0 absent,
1 open, 2 sealed, 3 opened), `commitmentOf(author, gameId, format, answer, salt)` works a commitment out, `games()`
gives the games set's address, and `eip712Domain()` gives the domain that an author signs in.

## How a commitment is worked out

It is the Keccak-256 of these nine words of 32 bytes each, one after the other. Addresses and numbers are padded with
zeros on the left, which is what `abi.encode` does.

1. `keccak256("OspexRecorder.answer.v1")`: `0x4b5c564132d18765ea281985627f24a33aad5fd5a3a800291e542a5dcd9327f9`
2. The chain's id (Polygon: 137)
3. The recorder's address
4. The games set's address
5. The author's address
6. The game's id
7. The format
8. The Keccak-256 of the answer's bytes, exactly as they are sent
9. The salt: zero for an open entry, never zero for a sealed one

**To seal,** take a new random salt of 32 bytes, work the commitment out on your own machine, and keep the salt and the
exact answer: without both, the entry can never be opened. Do not send a reveal before the start. It would be refused,
and the answer and the salt would be public all the same.

## What an author signs

EIP-712 typed data, with a plain key. The signature is 65 bytes: `r`, `s` and `v`, with `v` 27 or 28. A contract wallet
records by `open` and `seal`, since no key's signature is that of its address.

```js
domain = { name: "OspexRecorder", version: "1", chainId: 137, verifyingContract: "<the recorder>" }

// for openFor
types = { Open: [
  { name: "author", type: "address" }, { name: "gameId", type: "uint256" }, { name: "format", type: "bytes32" },
  { name: "answer", type: "string" }, { name: "expiry", type: "uint256" } ] }

// for sealFor
types = { Seal: [
  { name: "author", type: "address" }, { name: "gameId", type: "uint256" }, { name: "format", type: "bytes32" },
  { name: "commitment", type: "bytes32" }, { name: "expiry", type: "uint256" } ] }
```

* The two types stand apart because a library such as ethers refuses one object that holds both.
* `expiry` is in seconds. The signature is taken only while the block's time is before it.
* A wallet shows the pick's text when the answer is valid UTF-8. An answer of other bytes needs a library that hashes
  the struct itself.
* A signature binds the chain's id, as a commitment does. On a copy of the chain with the same id, a signed entry can be
  recorded again.

**To check your own sums:** chain 137, recorder `0x1111…1111` and games set `0x2222…2222` (each of one digit, forty
times), game 782, format 4, answer `Toronto −7.5 – “déjà vu”` (34 bytes in UTF-8), salt 5, expiry 1800000000. The
author's key is the Keccak-256 of the text `a made-up author for the recorder's tests`, so never use it for anything:
its address is `0xF02b60DA7631B1ED43d7d98220265e1212FB3321`.

| | Open | Seal |
| --- | --- | --- |
| Commitment | `0xe320ef9c75f9cc52caa8b66336fba034293066547ba2ad9b3186aaa18fd09ddb` | `0xa77b4fd348ee3d1119c30f0e5dd6e0af749b0d06c1054e618104f24d697107b3` |
| Digest to sign | `0x915d674da5dc71e7d006e9ada33a3b6a80356857c5dc6ce5ed24d5d8523d0dbd` | `0x2e2e04b3d5fa8c278824daffceba6c273ca66c949ff021c40c17f9f987755783` |

The two signatures are in [`test/RecorderVectors.t.sol`](test/RecorderVectors.t.sol).

## What an entry proves, and what it does not

It proves that this address sent or signed these exact bytes, or for a sealed entry this commitment, and that the chain
took them before the start that the games set had on record. Wait until the block is final before you rely on it.

It does not prove:

* **who or what wrote the answer.** It shows a key, and a key can be shared or stolen. Anyone can copy an open answer
  and send it under their own address.
* **that the answer is true, or even readable,** or that a price it names could be had.
* **that play had not begun.** The start on record can be later than the real one.
* **that anything stands behind a sealed entry.** It shows that a commitment was recorded before the start, and one that
  is never opened says nothing. Someone can seal many and open the ones that won, so count the ones that stay sealed.
  Nor does it show that its author knew what stands behind it.
* **that the author opened it.** A reveal shows that someone held the answer and the salt.
* **that it is the author's only entry.** Read all of them, the opposite ones too.

## What can never change

There is no owner, no fee, no pause and no upgrade. The recorder trusts one thing, the games set at the address that it
was deployed with, and that address is fixed. No entry can be changed or removed, by its author or by anyone else, so
put nothing private in an answer. It has no function that takes coin. Coin that is forced into it, and tokens that are
sent to it, stay there for good.

## In place of an audit

No audit firm has looked at this contract. It was written with an AI model. This was done instead: a test for each path
and each refusal; a test for each thing that it must never do, which was seen to fail with that fault put in; a long
random run that holds every entry against its first state; a run on Polygon's own games set, on a copy of the chain at
one block; and three reviews before it was merged, by AI models of three other makers.

## Build, test, read back

It needs [Foundry](https://getfoundry.sh). Clone with `--recurse-submodules`, then `forge build` and `forge test`. The
tests on a copy of Polygon run when `POLYGON_RPC_URL` names a node that keeps old blocks.

To hold a deployed recorder against this build, with a game that is live, and without sending anything:

```
forge script script/ReadBack.s.sol --rpc-url <node> --sig "run(address,uint256)" <recorder> <gameId>
```
