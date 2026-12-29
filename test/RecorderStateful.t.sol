// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {VERIFIED} from "./Constants.sol";
import {EntryHashes} from "./EntryHashes.sol";
import {StandInGames} from "./StandInGames.sol";
import {TypedData} from "./TypedData.sol";

/// @dev Plays the recorder at random, a few authors on a few games with a few answers, so that calls meet each
///      other's entries. It works out for itself how each call must end and what each entry must then say. It reads
///      every entry again after every step and holds it against that, and never against what the recorder said
///      before.
contract RecorderPlayer is Test {
    /// @dev Which entry a step is about; each number is brought into its range.
    struct Choice {
        uint256 author;
        uint256 game;
        uint256 format;
        uint256 answer;
        uint256 salt;
    }

    /// @dev An entry that was let in, and the start and the state that it must have now.
    struct Kept {
        address author;
        uint256 gameId;
        bytes32 format;
        string answer;
        bytes32 salt;
        bytes32 commitment;
        uint64 start;
        State state;
    }

    /// @dev What was signed, and by which author's key. The signature itself is made again when it is sent: the
    ///      same key gives the same one.
    struct Signed {
        Choice choice;
        State state;
        uint256 expiry;
        uint256 signer;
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

    /// @dev Sends what others signed and opens what others sealed. It is no author of the run.
    address internal constant SENDER = address(0x5E4D);

    OspexRecorder internal immutable i_recorder;
    StandInGames internal immutable i_games;

    /// @dev The authors, and their keys. Each key is the Keccak-256 of a text that says what it is, which is
    ///      `an author of the random run, number ` and the author's place, so never use one for anything.
    address[AUTHORS] internal s_accounts;
    uint256[AUTHORS] internal s_keys;

    /// @dev The run's own clock: every step sets the chain's time from it.
    uint256 internal s_now = FIRST_TIME;

    Kept[] internal s_kept;
    Signed[] internal s_signed;

    /// @dev An entry's place in the list, counted from one; zero for a key that nothing was let in under.
    mapping(bytes32 key => uint256 place) internal s_places;

    /// @dev The entries that came in by a call that was their own author's word, sent or signed.
    mapping(bytes32 key => bool itsAuthors) internal s_authors;

    /// @dev How many calls of each kind succeeded.
    mapping(Action action => uint256 count) public succeeded;

    /// @dev How many of the new entries came in by a signature.
    uint256 public sentForOthers;

    /// @dev How many calls were refused.
    uint256 public refused;

    /// @dev How many calls ended otherwise than the rules say, either way.
    uint256 public surprises;

    /// @dev How often an entry was read with another start than the games set gave when it was made.
    uint256 public wrongStarts;

    /// @dev How often an entry that came in open was read as anything else.
    uint256 public openEntriesChanged;

    /// @dev How often a sealed entry was read as anything but sealed before it was opened, and opened after.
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
        for (uint256 i; i < AUTHORS; ++i) {
            (s_accounts[i], s_keys[i]) =
                makeAddrAndKey(string.concat("an author of the random run, number ", vm.toString(i)));
        }
    }

    function open(Choice memory choice) external step {
        choice.salt = 0;
        Kept memory entry = _entry(choice, State.Open);
        bytes memory data = abi.encodeCall(IOspexRecorder.open, (entry.gameId, entry.format, entry.answer));
        _new(entry, entry.author, data, true);
    }

    function seal(Choice memory choice) external step {
        Kept memory entry = _entry(choice, State.Sealed);
        bytes memory data = abi.encodeCall(IOspexRecorder.seal, (entry.gameId, entry.format, entry.commitment));
        _new(entry, entry.author, data, true);
    }

    function sign(Choice memory choice, bool openly, uint256 signer, uint256 life) external step {
        uint256 author = choice.author % AUTHORS;
        signer %= AUTHORS + 1;
        s_signed.push(
            Signed({
                choice: Choice({
                    author: author,
                    game: choice.game % GAMES,
                    format: choice.format % FORMATS,
                    answer: choice.answer % ANSWERS,
                    salt: openly ? 0 : choice.salt % SALTS
                }),
                state: openly ? State.Open : State.Sealed,
                expiry: s_now + bound(life, 1, LONGEST_LIFE),
                signer: signer == AUTHORS ? author : signer
            })
        );
    }

    function sendSigned(uint256 place) external step {
        uint256 count = s_signed.length;
        if (count == 0) return;
        Signed memory signed = s_signed[count - 1 - place % (count < RECENT ? count : RECENT)];
        Kept memory entry = _entry(signed.choice, signed.state);
        bytes memory data = _signedCall(entry, signed.expiry, s_keys[signed.signer]);
        bool itsAuthors = signed.signer == signed.choice.author && s_now < signed.expiry;
        if (_new(entry, SENDER, data, itsAuthors)) ++sentForOthers;
    }

    function reveal(uint256 place, uint256 author) external step {
        if (s_kept.length == 0) return;
        Kept memory entry = s_kept[place % s_kept.length];
        if (author % RARITY == 0) entry.author = s_accounts[author / RARITY % AUTHORS];
        entry.commitment = _commitment(entry);
        uint256 found = s_places[_key(entry)];
        bool allowed = entry.salt != 0 && found != 0 && s_kept[found - 1].state == State.Sealed
            && s_now >= s_kept[found - 1].start;
        bytes memory data =
            abi.encodeCall(IOspexRecorder.reveal, (entry.author, entry.gameId, entry.format, entry.answer, entry.salt));
        if (_call(Action.Reveal, SENDER, data, allowed) && allowed) s_kept[found - 1].state = State.Opened;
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
    ///      signed them. The commitment that an author or the sender would work out is looked for under every author
    ///      and under the sender, since a seal's can be stored under anyone just as it was given.
    function entriesOfNoAuthorsMaking() external view returns (uint256 count) {
        uint256 choices = GAMES * FORMATS * ANSWERS * SALTS;
        for (uint256 i; i < (AUTHORS + 1) * choices; ++i) {
            Kept memory entry = _entry(
                Choice({
                    author: 0,
                    game: i / (FORMATS * ANSWERS * SALTS),
                    format: i / (ANSWERS * SALTS),
                    answer: i / SALTS,
                    salt: i
                }),
                State.Absent
            );
            entry.author = _authorOrSender(i / choices);
            entry.commitment = _commitment(entry);
            for (uint256 j; j <= AUTHORS; ++j) {
                entry.author = _authorOrSender(j);
                (, State state) = i_recorder.getRecord(entry.author, entry.gameId, entry.format, entry.commitment);
                if (state != State.Absent && !s_authors[_key(entry)]) ++count;
            }
        }
    }

    /// @dev Sends a new entry. `itsAuthors` says whether this call is its author's word, sent or signed and live. An
    ///      entry that came in against the rules is a surprise, and is not followed.
    function _new(Kept memory entry, address sender, bytes memory data, bool itsAuthors) private returns (bool ok) {
        bytes32 key = _key(entry);
        entry.start = _startAhead(entry.gameId);
        bool allowed = itsAuthors && entry.start != 0 && s_places[key] == 0;
        ok = _call(entry.state == State.Open ? Action.Open : Action.Seal, sender, data, allowed);
        if (ok && itsAuthors) s_authors[key] = true;
        if (!ok || !allowed) return ok;
        s_kept.push(entry);
        s_places[key] = s_kept.length;
    }

    /// @dev The start that the games set gives for a game that takes entries now, and zero for any other game.
    function _startAhead(uint256 gameId) private view returns (uint64 start) {
        if (i_games.refusesStatus() || i_games.refusesStart()) return 0;
        if (i_games.getGameStatus(gameId) != VERIFIED) return 0;
        start = i_games.getGameStart(gameId);
        if (s_now >= start) return 0;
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
            if (start != entry.start) ++wrongStarts;
            if (state == entry.state) continue;
            if (entry.state == State.Open) ++openEntriesChanged;
            else ++sealedEntriesMischanged;
        }
    }

    function _entry(Choice memory choice, State state) private view returns (Kept memory entry) {
        entry.author = s_accounts[choice.author % AUTHORS];
        entry.gameId = choice.game % GAMES;
        entry.format = bytes32(1 + choice.format % FORMATS);
        entry.answer = vm.toString(choice.answer % ANSWERS);
        entry.salt = bytes32(choice.salt % SALTS);
        entry.commitment = _commitment(entry);
        entry.state = state;
    }

    function _authorOrSender(uint256 place) private view returns (address) {
        return place == AUTHORS ? SENDER : s_accounts[place];
    }

    function _signedCall(Kept memory e, uint256 expiry, uint256 key) private view returns (bytes memory) {
        if (e.state == State.Open) {
            bytes memory forOpen = _sign(key, TypedData.openFields(e.author, e.gameId, e.format, e.answer, expiry));
            return abi.encodeCall(IOspexRecorder.openFor, (e.author, e.gameId, e.format, e.answer, expiry, forOpen));
        }
        bytes memory forSeal = _sign(key, TypedData.sealFields(e.author, e.gameId, e.format, e.commitment, expiry));
        return abi.encodeCall(IOspexRecorder.sealFor, (e.author, e.gameId, e.format, e.commitment, expiry, forSeal));
    }

    function _sign(uint256 key, bytes32 fields) private view returns (bytes memory) {
        return TypedData.sign(key, TypedData.digest(address(i_recorder), fields));
    }

    function _commitment(Kept memory e) private view returns (bytes32) {
        return
            EntryHashes.commitment(
                address(i_recorder), address(i_games), e.author, e.gameId, e.format, e.answer, e.salt
            );
    }

    function _key(Kept memory entry) private pure returns (bytes32) {
        return EntryHashes.key(entry.author, entry.gameId, entry.format, entry.commitment);
    }
}

contract RecorderStatefulTest is Test {
    /// @dev The draw that has `reveal` name the run's second author, whose entry it is not.
    uint256 internal constant SECOND_AUTHOR = 3;

    /// @dev A draw that leaves the way clear, and one that does not.
    uint256 internal constant CLEAR = 1;
    uint256 internal constant BARRED = 0;

    uint256 internal constant MOST = type(uint256).max;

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
        assertEq(player.wrongStarts(), 0, "a saved start is not the one that the games set gave");
        assertEq(player.openEntriesChanged(), 0, "an open entry changed");
        assertEq(player.sealedEntriesMischanged(), 0, "a sealed entry is not as its reveals left it");
        assertEq(player.surprises(), 0, "a call ended otherwise than the rules say");
    }

    function test_theRunCanReachEveryEnding() public {
        RecorderPlayer.Choice memory choice;
        player.open(choice);
        player.open(choice);
        choice.salt = 1;
        player.seal(choice);
        player.sign(choice, true, 0, MOST);
        choice.answer = 1;
        player.sign(choice, true, 0, MOST);
        player.sign(choice, false, 0, MOST);
        player.sign(choice, false, 1, MOST);
        for (uint256 i; i < 4; ++i) {
            player.sendSigned(i);
        }
        player.sendSigned(1);
        player.reveal(1, 0);
        for (uint256 i; i < 6; ++i) {
            player.wait(MOST);
        }
        player.reveal(1, SECOND_AUTHOR);
        player.reveal(1, 0);
        player.reveal(1, 0);
        player.reveal(0, 0);
        choice.salt = 2;
        player.seal(choice);
        _assertEndings({opens: 2, seals: 2, bySignature: 2, refusals: 9});
        assertEq(uint8(player.kept(0).state), uint8(State.Open));
        assertEq(uint8(player.kept(1).state), uint8(State.Opened));

        player.changeGame(0, 0, CLEAR, MOST);
        player.sign(choice, false, 0, 1);
        player.wait(1);
        player.sendSigned(0);
        player.silenceGames(true, BARRED);
        player.seal(choice);
        player.silenceGames(true, CLEAR);
        player.changeGame(0, 1, BARRED, MOST);
        player.seal(choice);
        player.changeGame(0, 0, CLEAR, MOST);
        player.seal(choice);
        _assertEndings({opens: 2, seals: 3, bySignature: 2, refusals: 12});
    }

    /// @dev How the calls so far have ended: these many well, one reveal among them, and the rest refused, each as
    ///      the rules say.
    function _assertEndings(uint256 opens, uint256 seals, uint256 bySignature, uint256 refusals) internal view {
        assertEq(player.succeeded(Action.Open), opens);
        assertEq(player.succeeded(Action.Seal), seals);
        assertEq(player.succeeded(Action.Reveal), 1);
        assertEq(player.sentForOthers(), bySignature);
        assertEq(player.refused(), refusals);
        assertEq(player.keptCount(), opens + seals);
        assertEq(player.entriesOfNoAuthorsMaking(), 0);
        invariant_theRulesHoldAfterEveryStep();
    }
}
