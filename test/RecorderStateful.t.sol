pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {StandInGames} from "./StandInGames.sol";

/// @dev Plays the recorder at random, a few authors on a few games with a few answers, so that calls meet each
///      other's entries. It keeps every entry that was let in with what the recorder first said of it, reads them
///      all again after every step, and holds every call's ending against the rules as they are written here.
contract RecorderPlayer is Test {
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

    uint256 internal constant AUTHORS = 3;
    uint256 internal constant GAMES = 3;
    uint256 internal constant FORMATS = 2;
    uint256 internal constant ANSWERS = 3;
    uint256 internal constant SALTS = 3;
    uint256 internal constant STATUSES = 7;
    uint8 internal constant VERIFIED = 2;
    uint256 internal constant FIRST_TIME = 1_800_000_000;
    uint256 internal constant LONGEST_WAIT = 1 hours;
    uint256 internal constant FARTHEST_START = 6 hours;

    OspexRecorder internal immutable i_recorder;
    StandInGames internal immutable i_games;

    /// @dev The run's own clock: every step sets the chain's time from it.
    uint256 internal s_now = FIRST_TIME;

    Kept[] internal s_kept;

    /// @dev An entry's place in the list, counted from one; zero for a key that nothing was let in under.
    mapping(bytes32 key => uint256 place) internal s_places;

    /// @dev How many calls of each kind succeeded.
    mapping(Action action => uint256 count) public succeeded;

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

    function open(uint256 author, uint256 game, uint256 format, uint256 answer) external step {
        Kept memory entry = _entry(author, game, format, answer, 0);
        entry.firstState = State.Open;
        _new(Action.Open, entry, abi.encodeCall(IOspexRecorder.open, (entry.gameId, entry.format, entry.answer)));
    }

    function seal(uint256 author, uint256 game, uint256 format, uint256 answer, uint256 salt) external step {
        Kept memory entry = _entry(author, game, format, answer, salt % SALTS);
        entry.firstState = State.Sealed;
        _new(Action.Seal, entry, abi.encodeCall(IOspexRecorder.seal, (entry.gameId, entry.format, entry.commitment)));
    }

    function reveal(uint256 place, uint256 author) external step {
        if (s_kept.length == 0) return;
        Kept memory entry = s_kept[place % s_kept.length];
        if (author % (AUTHORS + 1) < AUTHORS) entry.author = _author(author);
        entry.commitment = _commitment(entry);
        uint256 found = s_places[_key(entry)];
        bool allowed = entry.salt != 0 && found != 0 && s_kept[found - 1].lastState == State.Sealed
            && s_now >= s_kept[found - 1].firstStart;
        bytes memory data =
            abi.encodeCall(IOspexRecorder.reveal, (entry.gameId, entry.format, entry.answer, entry.salt));
        _call(Action.Reveal, entry.author, data, allowed);
    }

    function wait(uint256 time) external step {
        s_now += bound(time, 1, LONGEST_WAIT);
    }

    function changeGame(uint256 game, uint256 status, bool verified, uint256 start) external step {
        uint8 newStatus = verified ? VERIFIED : uint8(status % STATUSES);
        uint256 newStart = bound(start, s_now - LONGEST_WAIT, s_now + FARTHEST_START);
        i_games.set(game % GAMES, newStatus, uint64(newStart));
    }

    function silenceGames(bool status, bool start, bool neither) external step {
        i_games.refuse(status && !neither, start && !neither);
    }

    function keptCount() external view returns (uint256) {
        return s_kept.length;
    }

    function kept(uint256 index) external view returns (Kept memory) {
        return s_kept[index];
    }

    function _new(Action action, Kept memory entry, bytes memory data) private {
        bool gameTakesIt = !i_games.refusesStatus() && !i_games.refusesStart() && _isAhead(entry.gameId);
        bytes32 key = _key(entry);
        if (!_call(action, entry.author, data, gameTakesIt && s_places[key] == 0)) return;
        (entry.firstStart, entry.lastState) =
            i_recorder.getRecord(entry.author, entry.gameId, entry.format, entry.commitment);
        if (entry.lastState != entry.firstState) ++surprises;
        s_kept.push(entry);
        s_places[key] = s_kept.length;
    }

    function _isAhead(uint256 gameId) private view returns (bool) {
        return i_games.getGameStatus(gameId) == VERIFIED && s_now < i_games.getGameStart(gameId);
    }

    function _call(Action action, address author, bytes memory data, bool allowed) private returns (bool ok) {
        vm.prank(author);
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

    function _entry(uint256 author, uint256 game, uint256 format, uint256 answer, uint256 salt)
        private
        view
        returns (Kept memory entry)
    {
        entry.author = _author(author);
        entry.gameId = game % GAMES;
        entry.format = bytes32(1 + format % FORMATS);
        entry.answer = vm.toString(answer % ANSWERS);
        entry.salt = bytes32(salt);
        entry.commitment = _commitment(entry);
    }

    function _author(uint256 author) private pure returns (address) {
        return address(uint160(0xA0 + author % AUTHORS));
    }

    function _commitment(Kept memory entry) private view returns (bytes32) {
        return i_recorder.commitmentOf(entry.author, entry.gameId, entry.format, entry.answer, entry.salt);
    }

    function _key(Kept memory entry) private pure returns (bytes32) {
        return keccak256(abi.encode(entry.author, entry.gameId, entry.format, entry.commitment));
    }
}

contract RecorderStatefulTest is Test {
    RecorderPlayer internal player;

    function setUp() public {
        StandInGames games = new StandInGames();
        player = new RecorderPlayer(new OspexRecorder(address(games)), games);
        targetContract(address(player));
        bytes4[] memory steps = new bytes4[](6);
        steps[0] = RecorderPlayer.open.selector;
        steps[1] = RecorderPlayer.seal.selector;
        steps[2] = RecorderPlayer.reveal.selector;
        steps[3] = RecorderPlayer.wait.selector;
        steps[4] = RecorderPlayer.changeGame.selector;
        steps[5] = RecorderPlayer.silenceGames.selector;
        targetSelector(FuzzSelector({addr: address(player), selectors: steps}));
    }

    function invariant_noStartEverChanges() public view {
        assertEq(player.startsChanged(), 0);
    }

    function invariant_anOpenEntryNeverChanges() public view {
        assertEq(player.openEntriesChanged(), 0);
    }

    function invariant_aSealedEntryChangesOnceAndToOpened() public view {
        assertEq(player.sealedEntriesMischanged(), 0);
    }

    function invariant_everyCallEndsAsTheRulesSay() public view {
        assertEq(player.surprises(), 0);
    }

    function test_theRunCanReachEveryEnding() public {
        player.open(0, 0, 0, 0);
        player.open(0, 0, 0, 0);
        player.seal(0, 0, 0, 0, 1);
        player.reveal(1, 0);
        for (uint256 i; i < 6; ++i) {
            player.wait(type(uint256).max);
        }
        player.reveal(1, 1);
        player.reveal(1, 0);
        player.reveal(1, 0);
        player.reveal(0, 0);
        player.seal(0, 0, 0, 0, 2);
        assertEq(player.succeeded(Action.Open), 1);
        assertEq(player.succeeded(Action.Seal), 1);
        assertEq(player.succeeded(Action.Reveal), 1);
        assertEq(player.refused(), 6);
        assertEq(player.surprises(), 0);
        assertEq(player.keptCount(), 2);
        assertEq(uint8(player.kept(0).lastState), uint8(State.Open));
        assertEq(player.kept(0).changes, 0);
        assertEq(uint8(player.kept(1).lastState), uint8(State.Opened));
        assertEq(player.kept(1).changes, 1);
    }
}
