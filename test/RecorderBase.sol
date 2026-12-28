// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm, VmSafe} from "forge-std/Vm.sol";
import {IGames} from "../src/IGames.sol";
import {Action, GameRead, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {VERIFIED} from "./Constants.sol";
import {StandInGames} from "./StandInGames.sol";
import {TypedData} from "./TypedData.sol";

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
    uint256 internal constant MAX_ANSWER_BYTES = 4096;
    bytes32 internal constant FORMAT = keccak256("a format");
    bytes32 internal constant OTHER_FORMAT = keccak256("another format");
    bytes32 internal constant SALT = keccak256("a salt");
    bytes32 internal constant OTHER_SALT = keccak256("another salt");
    string internal constant ANSWER = "New Orleans +7.5, two units: Toronto has played three nights out of four.";
    string internal constant OTHER_ANSWER = "Toronto -7.5, one unit: New Orleans is without its two best guards.";
    uint256 internal constant SIGNATURE_LIFE = 5 minutes;
    uint256 internal constant LETTERS = 26;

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
    uint256 internal constant ENTRIES_SLOT = 2;

    /// @dev Where every chain keeps its own check of a signature.
    address internal constant SIGNATURE_CHECK = address(1);

    address internal immutable AUTHOR;
    address internal immutable OTHER_AUTHOR;

    /// @dev Sends for others. It signs nothing, and no entry of these tests is its own.
    address internal immutable SENDER = makeAddr("sender");

    /// @dev The key that signs every transaction of these tests. It is never the sender the recorder sees, so an
    ///      entry stored under it would show.
    address internal immutable ORIGIN = makeAddr("origin");

    /// @dev The made-up keys of the authors that sign.
    mapping(address author => uint256 key) internal s_keys;

    StandInGames internal games;
    OspexRecorder internal recorder;

    constructor() {
        AUTHOR = _makeAuthor("author");
        OTHER_AUTHOR = _makeAuthor("other author");
    }

    function setUp() public virtual {
        games = new StandInGames();
        games.set(GAME, VERIFIED, START);
        games.set(OTHER_GAME, VERIFIED, START);
        recorder = new OspexRecorder(address(games));
        vm.warp(START - 1 hours);
    }

    function _makeAuthor(string memory name) internal returns (address author) {
        uint256 key;
        (author, key) = makeAddrAndKey(name);
        s_keys[author] = key;
    }

    function _pick() internal view returns (Pick memory) {
        return Pick({author: AUTHOR, gameId: GAME, format: FORMAT, answer: ANSWER, salt: SALT});
    }

    function _pickSaying(string memory answer) internal view returns (Pick memory pick) {
        pick = _pick();
        pick.answer = answer;
    }

    /// @dev A pick from the fuzzer whose form is right. The recorder itself is no author: it calls nobody but its
    ///      games set and the signature check.
    function _assumeWellFormed(Pick memory pick) internal virtual {
        vm.assume(pick.author != address(recorder));
        vm.assume(pick.format != 0);
        vm.assume(bytes(pick.answer).length != 0 && bytes(pick.answer).length <= MAX_ANSWER_BYTES);
    }

    /// @dev Text of exactly `length` bytes, no two blocks of it alike.
    function _text(uint256 length) internal pure returns (string memory) {
        bytes memory text = new bytes(length);
        for (uint256 i; i < length; ++i) {
            text[i] = bytes1(uint8(bytes1("a")) + uint8(uint256(keccak256(abi.encode(i))) % LETTERS));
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
        if (action == Action.Reveal) {
            return
                abi.encodeCall(IOspexRecorder.reveal, (pick.author, pick.gameId, pick.format, pick.answer, pick.salt));
        }
        return _newEntry(action, pick, _commitmentFor(action, pick));
    }

    /// @dev The call that makes a new entry: here the author's own. A seal takes `commitment`, whatever it is.
    function _newEntry(Action action, Pick memory pick, bytes32 commitment)
        internal
        view
        virtual
        returns (bytes memory)
    {
        if (action == Action.Open) {
            return abi.encodeCall(IOspexRecorder.open, (pick.gameId, pick.format, pick.answer));
        }
        return abi.encodeCall(IOspexRecorder.seal, (pick.gameId, pick.format, commitment));
    }

    /// @dev Who sends a new entry: here its author.
    function _newEntrySender(Pick memory pick) internal view virtual returns (address) {
        return pick.author;
    }

    function _senderOf(Action action, Pick memory pick) internal view returns (address) {
        return action == Action.Reveal ? SENDER : _newEntrySender(pick);
    }

    /// @dev The call that makes a new entry, signed by its author with a life of `SIGNATURE_LIFE` from now.
    function _signedByAuthor(Action action, Pick memory pick, bytes32 commitment) internal view returns (bytes memory) {
        uint256 expiry = block.timestamp + SIGNATURE_LIFE;
        bytes memory signature = TypedData.sign(s_keys[pick.author], _digest(action, pick, commitment, expiry));
        return _signedCall(action, pick, commitment, expiry, signature);
    }

    function _signedCall(Action action, Pick memory pick, bytes32 commitment, uint256 expiry, bytes memory signature)
        internal
        pure
        returns (bytes memory)
    {
        if (action == Action.Open) {
            return abi.encodeCall(
                IOspexRecorder.openFor, (pick.author, pick.gameId, pick.format, pick.answer, expiry, signature)
            );
        }
        return
            abi.encodeCall(
                IOspexRecorder.sealFor, (pick.author, pick.gameId, pick.format, commitment, expiry, signature)
            );
    }

    function _digest(Action action, Pick memory pick, bytes32 commitment, uint256 expiry)
        internal
        view
        returns (bytes32)
    {
        return TypedData.digest(address(recorder), _fields(action, pick, commitment, expiry));
    }

    function _fields(Action action, Pick memory pick, bytes32 commitment, uint256 expiry)
        internal
        pure
        returns (bytes32)
    {
        if (action == Action.Open) {
            return TypedData.openFields(pick.author, pick.gameId, pick.format, pick.answer, expiry);
        }
        return TypedData.sealFields(pick.author, pick.gameId, pick.format, commitment, expiry);
    }

    /// @dev Sends a call as `sender`, through ORIGIN, and keeps all that it did.
    function _send(address sender, uint256 value, bytes memory data) internal returns (Outcome memory outcome) {
        vm.recordLogs();
        vm.startStateDiffRecording();
        vm.prank(sender, ORIGIN);
        (outcome.ok, outcome.returned) = address(recorder).call{value: value, gas: CALL_GAS}(data);
        outcome.gasUsed = vm.lastCallGas().gasTotalUsed;
        outcome.accesses = vm.stopAndReturnStateDiff();
        outcome.logs = vm.getRecordedLogs();
    }

    /// @dev The usual call for this entry is taken.
    function _accept(Action action, Pick memory pick, uint64 start) internal {
        _acceptCall(_senderOf(action, pick), _callData(action, pick), action, pick, start);
    }

    /// @dev The usual call for this entry is refused.
    function _refuse(Action action, Pick memory pick, bytes memory reason) internal {
        _refuseCall(_senderOf(action, pick), _callData(action, pick), action, pick, reason);
    }

    /// @dev The call succeeds and does all that it should and no more: its return, its one event with every field,
    ///      its one stored word, and its calls out.
    function _acceptCall(address sender, bytes memory data, Action action, Pick memory pick, uint64 start) internal {
        Outcome memory outcome = _send(sender, 0, data);
        bytes32 commitment = _commitmentFor(action, pick);
        assertTrue(outcome.ok, "the call was refused");
        assertEq(outcome.returned, action == Action.Open ? abi.encode(commitment) : bytes(""), "the return");
        _assertEvent(outcome.logs, action, pick, commitment, start);
        _assertStored(outcome.accesses, action, pick, commitment, start);
        _assertCallsOut(_callsOut(outcome.accesses), _isSigned(data), action, pick.gameId);
        _assertRecord(pick, commitment, start, _stateAfter(action));
    }

    /// @dev The call is refused with exactly `reason`, sends no event, calls nobody that it should not, and leaves
    ///      the entry as it was.
    function _refuseCall(address sender, bytes memory data, Action action, Pick memory pick, bytes memory reason)
        internal
        returns (Outcome memory outcome)
    {
        bytes32 commitment = _commitmentFor(action, pick);
        (uint64 start, State state) = recorder.getRecord(pick.author, pick.gameId, pick.format, commitment);
        outcome = _send(sender, 0, data);
        assertFalse(outcome.ok, "the call was not refused");
        assertEq(outcome.returned, reason, "the reason");
        assertEq(outcome.logs.length, 0, "an event from a refused call");
        _callsOut(outcome.accesses);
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

    /// @dev The recorder's own calls in the order that it made them, each a static one to its games set or to the
    ///      signature check.
    function _callsOut(VmSafe.AccountAccess[] memory accesses)
        internal
        view
        returns (VmSafe.AccountAccess[] memory calls)
    {
        calls = new VmSafe.AccountAccess[](accesses.length);
        uint256 count;
        for (uint256 i; i < accesses.length; ++i) {
            if (accesses[i].accessor != address(recorder)) continue;
            if (accesses[i].kind > VmSafe.AccountAccessKind.SelfDestruct) continue;
            assertEq(uint8(accesses[i].kind), uint8(VmSafe.AccountAccessKind.StaticCall), "the kind of call");
            address called = accesses[i].account;
            assertTrue(called == recorder.games() || called == SIGNATURE_CHECK, "who is called");
            calls[count++] = accesses[i];
        }
        assembly ("memory-safe") {
            mstore(calls, count)
        }
    }

    function _isSigned(bytes memory data) private pure returns (bool) {
        bytes4 selector = bytes4(data);
        return selector == IOspexRecorder.openFor.selector || selector == IOspexRecorder.sealFor.selector;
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

    /// @dev A signed entry has its signature checked first. A new entry reads the game's status and then its start.
    ///      A reveal calls nothing.
    function _assertCallsOut(VmSafe.AccountAccess[] memory calls, bool signed, Action action, uint256 gameId)
        private
        view
    {
        bytes[2] memory reads =
            [abi.encodeCall(IGames.getGameStatus, (gameId)), abi.encodeCall(IGames.getGameStart, (gameId))];
        uint256 first = signed ? 1 : 0;
        assertEq(calls.length, action == Action.Reveal ? 0 : first + reads.length, "the calls out");
        if (signed) assertEq(calls[0].account, SIGNATURE_CHECK, "the signature check");
        for (uint256 i = first; i < calls.length; ++i) {
            assertEq(calls[i].account, recorder.games(), "the games set");
            assertEq(calls[i].data, reads[i - first], "what is asked");
        }
    }

    function _alreadyRecorded(bytes32 key) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.AlreadyRecorded.selector, key);
    }

    function _notSealed(bytes32 key) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.NotSealed.selector, key);
    }

    function _notSigned(address author) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.NotSignedByAuthor.selector, author);
    }

    function _expired(uint256 expiry) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.SignatureExpired.selector, expiry);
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
