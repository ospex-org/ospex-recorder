pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm, VmSafe} from "forge-std/Vm.sol";
import {IGames} from "../src/IGames.sol";
import {Action, GameRead, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {StandInGames} from "./StandInGames.sol";

/// @dev What a test sends and what it expects are written here once. The commitment, the entry's key and the
///      stored word are worked out by hand, from the README's description, and never by asking the recorder.
abstract contract RecorderBase is Test {
    /// @dev An answer and what it is recorded under. For an open entry the salt is not looked at.
    struct Pick {
        address author;
        uint256 gameId;
        bytes32 format;
        string answer;
        bytes32 salt;
    }

    /// @dev What one call to the recorder did.
    struct Outcome {
        bool ok;
        bytes returned;
        uint256 gasUsed;
        Vm.Log[] logs;
        VmSafe.AccountAccess[] accesses;
    }

    uint64 internal constant START = 1_800_000_000;
    uint256 internal constant GAME = 782;
    uint256 internal constant OTHER_GAME = 783;
    uint8 internal constant VERIFIED = 2;
    uint256 internal constant MAX_ANSWER_BYTES = 4096;
    bytes32 internal constant FORMAT = keccak256("a format");
    bytes32 internal constant OTHER_FORMAT = keccak256("another format");
    bytes32 internal constant SALT = keccak256("a salt");
    bytes32 internal constant OTHER_SALT = keccak256("another salt");
    string internal constant ANSWER = "New Orleans +7.5, two units: Toronto has played three nights out of four.";
    string internal constant OTHER_ANSWER = "Toronto -7.5, one unit: New Orleans is without its two best guards.";

    /// @dev The Keccak-256 of `OspexRecorder.answer.v1`, worked out with another tool.
    bytes32 internal constant DOMAIN = 0x4b5c564132d18765ea281985627f24a33aad5fd5a3a800291e542a5dcd9327f9;

    /// @dev The event's signature as a reader of the chain writes it.
    bytes32 internal constant RECORDED =
        keccak256("Recorded(address,uint256,bytes32,bytes32,uint8,uint64,string,bytes32)");

    /// @dev The stored word: the start in the low 64 bits and the state in the 8 above them.
    uint256 internal constant START_BITS = 64;

    /// @dev What a call is given: more than the longest answer needs, and little enough that a games set which
    ///      burns all that it gets leaves the test its own.
    uint256 internal constant CALL_GAS = 1_000_000;

    /// @dev The storage slot that the entries' mapping is declared at.
    uint256 internal constant ENTRIES_SLOT = 0;

    address internal immutable AUTHOR = makeAddr("author");
    address internal immutable OTHER_AUTHOR = makeAddr("other author");

    /// @dev The key that signs every transaction of these tests. It is never the sender the recorder sees, so an
    ///      entry stored under it would show.
    address internal immutable ORIGIN = makeAddr("origin");

    StandInGames internal games;
    OspexRecorder internal recorder;

    function setUp() public virtual {
        games = new StandInGames();
        games.set(GAME, VERIFIED, START);
        games.set(OTHER_GAME, VERIFIED, START);
        recorder = new OspexRecorder(address(games));
        vm.warp(START - 1 hours);
    }

    function _pick() internal view returns (Pick memory) {
        return Pick({author: AUTHOR, gameId: GAME, format: FORMAT, answer: ANSWER, salt: SALT});
    }

    function _pickSaying(string memory answer) internal view returns (Pick memory pick) {
        pick = _pick();
        pick.answer = answer;
    }

    /// @dev A pick from the fuzzer whose form is right. The recorder itself is no author: it calls nobody but its
    ///      games set.
    function _assumeWellFormed(Pick memory pick) internal view {
        vm.assume(pick.author != address(recorder));
        vm.assume(pick.format != 0);
        vm.assume(bytes(pick.answer).length != 0 && bytes(pick.answer).length <= MAX_ANSWER_BYTES);
    }

    /// @dev Text of exactly `length` bytes, no two blocks of it alike.
    function _text(uint256 length) internal pure returns (string memory) {
        bytes memory text = new bytes(length);
        for (uint256 i; i < length; ++i) {
            text[i] = bytes1(uint8(bytes1("a")) + uint8(uint256(keccak256(abi.encode(i))) % 26));
        }
        return string(text);
    }

    /// @dev The nine words of a commitment laid end to end and hashed.
    function _commitment(Pick memory pick, bytes32 salt) internal view returns (bytes32) {
        return keccak256(
            bytes.concat(
                bytes.concat(DOMAIN, bytes32(block.chainid), _word(address(recorder)), _word(recorder.games())),
                bytes.concat(_word(pick.author), bytes32(pick.gameId), pick.format, keccak256(bytes(pick.answer)), salt)
            )
        );
    }

    /// @dev The commitment that a call stores or looks for: an open entry's has a salt of zero.
    function _commitmentFor(Action action, Pick memory pick) internal view returns (bytes32) {
        return _commitment(pick, action == Action.Open ? bytes32(0) : pick.salt);
    }

    function _key(Action action, Pick memory pick) internal view returns (bytes32) {
        return _keyOf(pick, _commitmentFor(action, pick));
    }

    function _keyOf(Pick memory pick, bytes32 commitment) internal pure returns (bytes32) {
        return keccak256(bytes.concat(_word(pick.author), bytes32(pick.gameId), pick.format, commitment));
    }

    function _word(address account) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(account)));
    }

    function _callData(Action action, Pick memory pick) internal view returns (bytes memory) {
        if (action == Action.Open) {
            return abi.encodeCall(IOspexRecorder.open, (pick.gameId, pick.format, pick.answer));
        }
        if (action == Action.Seal) {
            return abi.encodeCall(IOspexRecorder.seal, (pick.gameId, pick.format, _commitmentFor(action, pick)));
        }
        return abi.encodeCall(IOspexRecorder.reveal, (pick.gameId, pick.format, pick.answer, pick.salt));
    }

    /// @dev Sends a call as `author`, through ORIGIN, and keeps all that it did.
    function _send(address author, uint256 value, bytes memory data) internal returns (Outcome memory outcome) {
        vm.recordLogs();
        vm.startStateDiffRecording();
        vm.prank(author, ORIGIN);
        (outcome.ok, outcome.returned) = address(recorder).call{value: value, gas: CALL_GAS}(data);
        outcome.gasUsed = vm.lastCallGas().gasTotalUsed;
        outcome.accesses = vm.stopAndReturnStateDiff();
        outcome.logs = vm.getRecordedLogs();
    }

    /// @dev The call succeeds and does all that it should and no more: its return, its one event with every field,
    ///      its one stored word, and its calls out.
    function _accept(Action action, Pick memory pick, uint64 start) internal {
        Outcome memory outcome = _send(pick.author, 0, _callData(action, pick));
        bytes32 commitment = _commitmentFor(action, pick);
        assertTrue(outcome.ok, "the call was refused");
        assertEq(outcome.returned, action == Action.Open ? abi.encode(commitment) : bytes(""), "the return");
        _assertEvent(outcome.logs, action, pick, commitment, start);
        _assertStored(outcome.accesses, action, pick, commitment, start);
        _assertCallsOut(outcome.accesses, action, pick.gameId);
        _assertRecord(pick, commitment, start, _stateAfter(action));
    }

    /// @dev The call is refused with exactly `reason`, sends no event, and leaves the entry as it was.
    function _refuse(Action action, Pick memory pick, bytes memory reason) internal {
        bytes32 commitment = _commitmentFor(action, pick);
        (uint64 start, State state) = recorder.getRecord(pick.author, pick.gameId, pick.format, commitment);
        Outcome memory outcome = _send(pick.author, 0, _callData(action, pick));
        assertFalse(outcome.ok, "the call was not refused");
        assertEq(outcome.returned, reason, "the reason");
        assertEq(outcome.logs.length, 0, "an event from a refused call");
        _assertRecord(pick, commitment, start, state);
    }

    function _assertRecord(Pick memory pick, bytes32 commitment, uint64 start, State state) internal view {
        (uint64 savedStart, State savedState) = recorder.getRecord(pick.author, pick.gameId, pick.format, commitment);
        assertEq(savedStart, start, "the saved start");
        assertEq(uint8(savedState), uint8(state), "the saved state");
    }

    function _stateAfter(Action action) internal pure returns (State) {
        if (action == Action.Open) return State.Open;
        return action == Action.Seal ? State.Sealed : State.Opened;
    }

    function _assertEvent(Vm.Log[] memory logs, Action action, Pick memory pick, bytes32 commitment, uint64 start)
        private
        view
    {
        assertEq(logs.length, 1, "one event");
        assertEq(logs[0].emitter, address(recorder), "the event's sender");
        assertEq(logs[0].topics.length, 4, "the event's topics");
        assertEq(logs[0].topics[0], RECORDED, "the event's signature");
        assertEq(logs[0].topics[1], _word(pick.author), "the event's author");
        assertEq(logs[0].topics[2], bytes32(pick.gameId), "the event's game");
        assertEq(logs[0].topics[3], pick.format, "the event's format");
        string memory answer = action == Action.Seal ? "" : pick.answer;
        bytes32 salt = action == Action.Reveal ? pick.salt : bytes32(0);
        assertEq(logs[0].data, abi.encode(commitment, uint8(action), start, answer, salt), "the event's data");
    }

    /// @dev Nothing is written but the entry's own slot, and the word that is left there is the start and the state.
    function _assertStored(
        VmSafe.AccountAccess[] memory accesses,
        Action action,
        Pick memory pick,
        bytes32 commitment,
        uint64 start
    ) private view {
        bytes32 slot = keccak256(abi.encode(_keyOf(pick, commitment), ENTRIES_SLOT));
        for (uint256 i; i < accesses.length; ++i) {
            for (uint256 j; j < accesses[i].storageAccesses.length; ++j) {
                VmSafe.StorageAccess memory access = accesses[i].storageAccesses[j];
                if (!access.isWrite) continue;
                assertEq(access.account, address(recorder), "whose storage");
                assertEq(access.slot, slot, "a write outside the entry's slot");
            }
        }
        uint256 word = uint256(start) | (uint256(_stateAfter(action)) << START_BITS);
        assertEq(vm.load(address(recorder), slot), bytes32(word), "the stored word");
    }

    /// @dev A new entry reads the game's status and then its start, both as static calls; a reveal calls nothing.
    function _assertCallsOut(VmSafe.AccountAccess[] memory accesses, Action action, uint256 gameId) private view {
        bytes[2] memory reads =
            [abi.encodeCall(IGames.getGameStatus, (gameId)), abi.encodeCall(IGames.getGameStart, (gameId))];
        uint256 calls;
        for (uint256 i; i < accesses.length; ++i) {
            if (accesses[i].accessor != address(recorder)) continue;
            if (accesses[i].kind > VmSafe.AccountAccessKind.SelfDestruct) continue;
            assertEq(uint8(accesses[i].kind), uint8(VmSafe.AccountAccessKind.StaticCall), "the kind of call");
            assertEq(accesses[i].account, recorder.games(), "who is called");
            assertLt(calls, reads.length, "a call too many");
            assertEq(accesses[i].data, reads[calls], "what is asked");
            ++calls;
        }
        assertEq(calls, action == Action.Reveal ? 0 : reads.length, "the calls out");
    }

    function _alreadyRecorded(bytes32 key) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.AlreadyRecorded.selector, key);
    }

    function _notSealed(bytes32 key) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.NotSealed.selector, key);
    }

    function _tooLate(uint256 gameId, uint64 start) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.TooLate.selector, gameId, start);
    }

    function _tooEarly(uint64 start) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.TooEarly.selector, start);
    }

    function _notVerified(uint256 gameId, uint256 status) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.GameNotVerified.selector, gameId, status);
    }

    function _readFailed(uint256 gameId, GameRead read) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.GameReadFailed.selector, gameId, uint8(read));
    }
}
