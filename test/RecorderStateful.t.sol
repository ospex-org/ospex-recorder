// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {VERIFIED} from "./Constants.sol";
import {StandInGames} from "./StandInGames.sol";
import {TypedData} from "./TypedData.sol";

/// @dev Plays the recorder at random, a few authors on a few games with a few answers, so that calls meet each
///      other's entries. It keeps every entry that was let in with what the recorder first said of it, reads them
///      all again after every step, and holds every call's ending against the rules as they are written here.
contract RecorderPlayer is Test {
    /// @dev Which entry a step is about; each number is brought into its range.
    struct Choice {
        uint256 author;
        uint256 game;
        uint256 format;
        uint256 answer;
        uint256 salt;
    }

    /// @dev An entry that was let in: what it is, what the recorder said of it first, and what became of it.
    struct Kept {
        address author;
        uint256 gameId;
        bytes32 format;
        string answer;
        bytes32 salt;
        bytes32 commitment;
        uint64 firstStart;
        State firstState;
        State lastState;
        uint256 changes;
    }

    /// @dev What was signed, by its author's key or by another. The signature itself is made again when it is sent:
    ///      the same key gives the same one.
    struct Signed {
        Choice choice;
        State state;
        uint256 expiry;
        uint256 key;
    }

    uint256 internal constant AUTHORS = 3;
    uint256 internal constant GAMES = 3;
    uint256 internal constant FORMATS = 2;
    uint256 internal constant ANSWERS = 3;
    uint256 internal constant SALTS = 3;
    uint256 internal constant STATUSES = 7;
    uint256 internal constant FIRST_TIME = 1_800_000_000;
    uint256 internal constant LONGEST_WAIT = 1 hours;
    uint256 internal constant LONGEST_LIFE = 6 hours;
    uint256 internal constant FARTHEST_START = 6 hours;

    /// @dev Of so many draws, one gives a game a status by chance, has the games set refuse one of its reads, or
    ///      opens an entry under an author by chance. The others leave the way clear, so that most calls can succeed.
    uint256 internal constant RARITY = 3;

    /// @dev How many of the newest signatures are drawn from. The older ones have mostly expired.
    uint256 internal constant RECENT = 4;

    /// @dev The made-up key of the first author; the others' follow it.
    uint256 internal constant FIRST_KEY = 0xA0;

    /// @dev Sends what others signed and opens what others sealed. It is no author of the run.
    address internal constant SENDER = address(0x5E4D);

    OspexRecorder internal immutable i_recorder;
    StandInGames internal immutable i_games;

    /// @dev The run's own clock: every step sets the chain's time from it.
    uint256 internal s_now = FIRST_TIME;

    Kept[] internal s_kept;
    Signed[] internal s_signed;

    /// @dev An entry's place in the list, counted from one; zero for a key that nothing was let in under.
    mapping(bytes32 key => uint256 place) internal s_places;

    /// @dev The entries that their own author sent or signed.
    mapping(bytes32 key => bool itsAuthors) internal s_authors;

    /// @dev How many calls of each kind succeeded.
    mapping(Action action => uint256 count) public succeeded;

    /// @dev How many of the new entries came in by a signature.
    uint256 public sentForOthers;

    /// @dev How many calls were refused.
    uint256 public refused;

    /// @dev How many calls ended otherwise than the rules say, either way.
    uint256 public surprises;

    /// @dev How often an entry was found with another start than its first.
    uint256 public startsChanged;

    /// @dev How often an entry that was let in open was found in another state than before.
    uint256 public openEntriesChanged;

    /// @dev How often a sealed entry was found changed for a second time, or into anything but opened.
    uint256 public sealedEntriesMischanged;

    modifier step() {
        vm.warp(s_now);
        _;
        _lookAgain();
    }

    constructor(OspexRecorder recorder, StandInGames games) {
        i_recorder = recorder;
        i_games = games;
        for (uint256 gameId; gameId < GAMES; ++gameId) {
            games.set(gameId, VERIFIED, uint64(FIRST_TIME + FARTHEST_START));
        }
    }

    function open(Choice memory choice) external step {
        choice.salt = 0;
        Kept memory entry = _entry(choice, State.Open);
        s_authors[_key(entry)] = true;
        bytes memory data = abi.encodeCall(IOspexRecorder.open, (entry.gameId, entry.format, entry.answer));
        _new(entry, entry.author, data, true);
    }

    function seal(Choice memory choice) external step {
        Kept memory entry = _entry(choice, State.Sealed);
        s_authors[_key(entry)] = true;
        bytes memory data = abi.encodeCall(IOspexRecorder.seal, (entry.gameId, entry.format, entry.commitment));
        _new(entry, entry.author, data, true);
    }

    function sign(Choice memory choice, bool openly, uint256 signer, uint256 life) external step {
        s_signed.push(
            Signed({
                choice: Choice({
                    author: choice.author % AUTHORS,
                    game: choice.game % GAMES,
                    format: choice.format % FORMATS,
                    answer: choice.answer % ANSWERS,
                    salt: openly ? 0 : choice.salt % SALTS
                }),
                state: openly ? State.Open : State.Sealed,
                expiry: s_now + bound(life, 1, LONGEST_LIFE),
                key: _authorKey(signer % (AUTHORS + 1) == AUTHORS ? choice.author : signer)
            })
        );
    }

    function sendSigned(uint256 place) external step {
        uint256 count = s_signed.length;
        if (count == 0) return;
        Signed memory signed = s_signed[count - 1 - place % (count < RECENT ? count : RECENT)];
        Kept memory entry = _entry(signed.choice, signed.state);
        bool byItsAuthor = vm.addr(signed.key) == entry.author;
        if (byItsAuthor) s_authors[_key(entry)] = true;
        bytes memory data = _signedCall(entry, signed.expiry, signed.key);
        if (_new(entry, SENDER, data, byItsAuthor && s_now < signed.expiry)) ++sentForOthers;
    }

    function reveal(uint256 place, uint256 author) external step {
        if (s_kept.length == 0) return;
        Kept memory entry = s_kept[place % s_kept.length];
        if (author % RARITY == 0) entry.author = vm.addr(_authorKey(author / RARITY));
        entry.commitment = _commitment(entry);
        uint256 found = s_places[_key(entry)];
        bool allowed = entry.salt != 0 && found != 0 && s_kept[found - 1].lastState == State.Sealed
            && s_now >= s_kept[found - 1].firstStart;
        bytes memory data =
            abi.encodeCall(IOspexRecorder.reveal, (entry.author, entry.gameId, entry.format, entry.answer, entry.salt));
        _call(Action.Reveal, SENDER, data, allowed);
    }

    function wait(uint256 time) external step {
        s_now += bound(time, 1, LONGEST_WAIT);
    }

    function changeGame(uint256 game, uint256 status, uint256 draw, uint256 start) external step {
        uint8 newStatus = draw % RARITY == 0 ? uint8(status % STATUSES) : VERIFIED;
        uint256 newStart = bound(start, s_now - LONGEST_WAIT, s_now + FARTHEST_START);
        i_games.set(game % GAMES, newStatus, uint64(newStart));
    }

    function silenceGames(bool status, uint256 draw) external step {
        bool silent = draw % RARITY == 0;
        i_games.refuse(silent && status, silent && !status);
    }

    function keptCount() external view returns (uint256) {
        return s_kept.length;
    }

    function kept(uint256 index) external view returns (Kept memory) {
        return s_kept[index];
    }

    /// @dev Of all the entries that this run can name, how many are there though their author neither sent nor
    ///      signed them. The sender's address is looked at as an author too.
    function entriesOfNoAuthorsMaking() external view returns (uint256 count) {
        for (uint256 i; i < (AUTHORS + 1) * GAMES * FORMATS * ANSWERS * SALTS; ++i) {
            uint256 author = i / (GAMES * FORMATS * ANSWERS * SALTS);
            Kept memory entry = _entry(
                Choice({
                    author: author,
                    game: i / (FORMATS * ANSWERS * SALTS),
                    format: i / (ANSWERS * SALTS),
                    answer: i / SALTS,
                    salt: i
                }),
                State.Absent
            );
            if (author == AUTHORS) {
                entry.author = SENDER;
                entry.commitment = _commitment(entry);
            }
            (, State state) = i_recorder.getRecord(entry.author, entry.gameId, entry.format, entry.commitment);
            if (state != State.Absent && !s_authors[_key(entry)]) ++count;
        }
    }

    /// @dev Sends a new entry. `mayEnter` says whether this call is its author's word, sent or signed and live.
    function _new(Kept memory entry, address sender, bytes memory data, bool mayEnter) private returns (bool ok) {
        bool gameTakesIt = !i_games.refusesStatus() && !i_games.refusesStart() && _isAhead(entry.gameId);
        bytes32 key = _key(entry);
        Action action = entry.firstState == State.Open ? Action.Open : Action.Seal;
        ok = _call(action, sender, data, mayEnter && gameTakesIt && s_places[key] == 0);
        if (!ok) return false;
        (entry.firstStart, entry.lastState) =
            i_recorder.getRecord(entry.author, entry.gameId, entry.format, entry.commitment);
        if (entry.lastState != entry.firstState) ++surprises;
        s_kept.push(entry);
        s_places[key] = s_kept.length;
    }

    function _isAhead(uint256 gameId) private view returns (bool) {
        return i_games.getGameStatus(gameId) == VERIFIED && s_now < i_games.getGameStart(gameId);
    }

    function _call(Action action, address sender, bytes memory data, bool allowed) private returns (bool ok) {
        vm.prank(sender);
        (ok,) = address(i_recorder).call(data);
        if (ok != allowed) ++surprises;
        if (ok) ++succeeded[action];
        else ++refused;
    }

    function _lookAgain() private {
        for (uint256 i; i < s_kept.length; ++i) {
            Kept storage entry = s_kept[i];
            (uint64 start, State state) =
                i_recorder.getRecord(entry.author, entry.gameId, entry.format, entry.commitment);
            if (start != entry.firstStart) ++startsChanged;
            if (state == entry.lastState) continue;
            entry.lastState = state;
            ++entry.changes;
            if (entry.firstState == State.Open) ++openEntriesChanged;
            else if (entry.changes > 1 || state != State.Opened) ++sealedEntriesMischanged;
        }
    }

    function _entry(Choice memory choice, State state) private view returns (Kept memory entry) {
        entry.author = vm.addr(_authorKey(choice.author));
        entry.gameId = choice.game % GAMES;
        entry.format = bytes32(1 + choice.format % FORMATS);
        entry.answer = vm.toString(choice.answer % ANSWERS);
        entry.salt = bytes32(choice.salt % SALTS);
        entry.commitment = _commitment(entry);
        entry.firstState = state;
    }

    function _signedCall(Kept memory e, uint256 expiry, uint256 key) private view returns (bytes memory) {
        if (e.firstState == State.Open) {
            bytes memory forOpen = _sign(key, TypedData.openFields(e.author, e.gameId, e.format, e.answer, expiry));
            return abi.encodeCall(IOspexRecorder.openFor, (e.author, e.gameId, e.format, e.answer, expiry, forOpen));
        }
        bytes memory forSeal = _sign(key, TypedData.sealFields(e.author, e.gameId, e.format, e.commitment, expiry));
        return abi.encodeCall(IOspexRecorder.sealFor, (e.author, e.gameId, e.format, e.commitment, expiry, forSeal));
    }

    function _sign(uint256 key, bytes32 fields) private view returns (bytes memory) {
        return TypedData.sign(key, TypedData.digest(address(i_recorder), fields));
    }

    function _authorKey(uint256 author) private pure returns (uint256) {
        return FIRST_KEY + author % AUTHORS;
    }

    function _commitment(Kept memory entry) private view returns (bytes32) {
        return i_recorder.commitmentOf(entry.author, entry.gameId, entry.format, entry.answer, entry.salt);
    }

    function _key(Kept memory entry) private pure returns (bytes32) {
        return keccak256(abi.encode(entry.author, entry.gameId, entry.format, entry.commitment));
    }
}

contract RecorderStatefulTest is Test {
    /// @dev The draw that has `reveal` name the run's second author, whose entry it is not.
    uint256 internal constant SECOND_AUTHOR = 3;

    RecorderPlayer internal player;

    function setUp() public {
        StandInGames games = new StandInGames();
        player = new RecorderPlayer(new OspexRecorder(address(games)), games);
        targetContract(address(player));
        bytes4[] memory steps = new bytes4[](8);
        steps[0] = RecorderPlayer.open.selector;
        steps[1] = RecorderPlayer.seal.selector;
        steps[2] = RecorderPlayer.sign.selector;
        steps[3] = RecorderPlayer.sendSigned.selector;
        steps[4] = RecorderPlayer.reveal.selector;
        steps[5] = RecorderPlayer.wait.selector;
        steps[6] = RecorderPlayer.changeGame.selector;
        steps[7] = RecorderPlayer.silenceGames.selector;
        targetSelector(FuzzSelector({addr: address(player), selectors: steps}));
    }

    /// @dev Looked at once, at the end of every run: an entry never goes away, so none is missed by that.
    function afterInvariant() public view {
        assertEq(player.entriesOfNoAuthorsMaking(), 0, "an entry that its author neither sent nor signed");
    }

    function invariant_theRulesHoldAfterEveryStep() public view {
        assertEq(player.startsChanged(), 0, "a saved start changed");
        assertEq(player.openEntriesChanged(), 0, "an open entry changed");
        assertEq(player.sealedEntriesMischanged(), 0, "a sealed entry changed twice, or into anything but opened");
        assertEq(player.surprises(), 0, "a call ended otherwise than the rules say");
    }

    function test_theRunCanReachEveryEnding() public {
        RecorderPlayer.Choice memory choice;
        player.open(choice);
        player.open(choice);
        choice.salt = 1;
        player.seal(choice);
        player.sign(choice, true, 0, 0);
        choice.answer = 1;
        player.sign(choice, true, 0, type(uint256).max);
        player.sign(choice, false, 0, type(uint256).max);
        player.sign(choice, false, 1, type(uint256).max);
        for (uint256 i; i < 4; ++i) {
            player.sendSigned(i);
        }
        player.sendSigned(1);
        player.reveal(1, 0);
        for (uint256 i; i < 6; ++i) {
            player.wait(type(uint256).max);
        }
        player.reveal(1, SECOND_AUTHOR);
        player.reveal(1, 0);
        player.reveal(1, 0);
        player.reveal(0, 0);
        choice.salt = 2;
        player.seal(choice);
        assertEq(player.succeeded(Action.Open), 2);
        assertEq(player.succeeded(Action.Seal), 2);
        assertEq(player.succeeded(Action.Reveal), 1);
        assertEq(player.sentForOthers(), 2);
        assertEq(player.refused(), 9);
        assertEq(player.surprises(), 0);
        assertEq(player.keptCount(), 4);
        assertEq(uint8(player.kept(0).lastState), uint8(State.Open));
        assertEq(player.kept(0).changes, 0);
        assertEq(uint8(player.kept(1).lastState), uint8(State.Opened));
        assertEq(player.kept(1).changes, 1);
        assertEq(player.entriesOfNoAuthorsMaking(), 0);
    }
}
