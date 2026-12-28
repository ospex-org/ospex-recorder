# The Ospex recorder

A small contract that writes a pick on a game to the chain before the game starts, under the address that sent it.
Anyone can use it. There is no money in it: it takes no bet, no fee and no token.

It is not deployed yet.

## The three calls

| Call | What it does | When |
| --- | --- | --- |
| `open(gameId, format, answer)` | Records an answer that everyone can read at once. Returns its commitment. | Before the start |
| `seal(gameId, format, commitment)` | Records that an answer exists, and shows only its commitment. | Before the start |
| `reveal(gameId, format, answer, salt)` | Opens the sender's own sealed entry, once. | At the start or any time after |

* `gameId` is a game's id in the Ospex games set, a contract on the same chain. A new entry is taken only while that
  contract says that the game is verified and its start is still ahead. The recorder keeps that start with the entry.
* `format` is an identifier of your choice, 32 bytes and not zero, that tells a reader how the answer is written.
* `answer` is text of 1 to 4,096 bytes. The recorder does not read it.
* The same entry twice is refused. Any number of different ones is not, on the same game too.

Each call that succeeds sends one event, `Recorded`, with the author, the game, the format, the commitment, the action
(0 open, 1 seal, 2 reveal), the saved start, the answer and the salt. The answer is kept in that event and nowhere else.
Every refusal has a name: they are in [`src/IOspexRecorder.sol`](src/IOspexRecorder.sol).

## The three reads

* `getRecord(author, gameId, format, commitment)` gives an entry's saved start and its state: 0 absent, 1 open,
  2 sealed, 3 opened. Another contract can use it to check an entry. It cannot read the answer.
* `commitmentOf(author, gameId, format, answer, salt)` works a commitment out.
* `games()` gives the games set's address.

## How a commitment is worked out

It is the Keccak-256 of these nine words of 32 bytes each, one after the other. Addresses and numbers are padded with
zeros on the left, which is what `abi.encode` does.

1. The Keccak-256 of the text `OspexRecorder.answer.v1`:
   `0x4b5c564132d18765ea281985627f24a33aad5fd5a3a800291e542a5dcd9327f9`
2. The chain's id (Polygon: 137)
3. The recorder's address
4. The games set's address
5. The author's address
6. The game's id
7. The format
8. The Keccak-256 of the answer's bytes, exactly as they are sent
9. The salt: zero for an open entry, never zero for a sealed one

To check your own sum: on chain 137, recorder `0x1111…1111`, games set `0x2222…2222`, author `0x3333…3333` (each of
one digit, forty times), game 782, format 4, answer `Toronto −7.5 – “déjà vu”` (34 bytes in UTF-8) and salt 5 give
`0x26c12a6c5e9af28f25277d349a47ff302aff403d29f29450f9f62c1c19a6d754`.

**To seal,** take a new random salt of 32 bytes, work the commitment out on your own machine, and keep the salt and the
exact answer: without both, the entry can never be opened. Do not send a reveal before the start. It would be refused,
and its text would be public all the same.

## What an entry proves, and what it does not

It proves that this address sent these exact bytes, or for a sealed entry this commitment, in a transaction that the
chain took before the start that the games set had on record. Wait until the block is final before you rely on it.

It does not prove:

* **who or what wrote the answer.** It shows a key, and a key can be shared or stolen. Anyone can copy an open answer
  and send it under their own address.
* **that the answer is true, or even readable,** or that a price it names could be had.
* **that play had not begun.** The start on record can be later than the real one.
* **that a sealed entry holds a pick, or that it will be opened.** Someone can seal many and open the ones that won, so
  count the ones that stay sealed.
* **that it is the author's only entry.** Read all of them, the opposite ones too.

## What can never change

There is no owner, no fee, no pause and no upgrade, and the games set's address is fixed. No entry can be changed or
removed, by its author or by anyone else. So put nothing private in an answer, and send the contract no coins or tokens:
it refuses every call that carries value, and what is forced on it stays there.

## In place of an audit

No audit firm has looked at this contract. This was done instead: a test for each path and each refusal; a test for
each thing that it must never do, which was seen to fail with that fault put in; a long random run that holds every
entry against its first state; a run on Polygon's own games set, on a copy of the chain at one block; and reviews by
three independent reviewers who did not write it, before it was merged.

## Build, test, read back

It needs [Foundry](https://getfoundry.sh). Clone with `--recurse-submodules`, then `forge build` and `forge test`. The
tests on a copy of Polygon run when `POLYGON_RPC_URL` names a node that keeps old blocks.

To hold a deployed recorder against this build, with a game that is live, and without sending anything:

```
forge script script/ReadBack.s.sol --rpc-url <node> --sig "run(address,uint256)" <recorder> <gameId>
```
