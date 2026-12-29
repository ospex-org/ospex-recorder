// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {VmSafe} from "forge-std/Vm.sol";
import {IERC5267} from "@openzeppelin/contracts/interfaces/IERC5267.sol";
import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {ANOTHER_CHAIN} from "./Constants.sol";
import {RecorderBase} from "./RecorderBase.sol";

/// @dev What the contract is: how it is made, all that it can be asked, how a commitment is worked out, and what
///      its code can and cannot do.
contract RecorderSurfaceTest is RecorderBase {
    string internal constant ARTIFACT = "out/OspexRecorder.sol/OspexRecorder.json";

    uint8 internal constant PUSH0 = 0x5f;
    uint8 internal constant PUSH32 = 0x7f;
    uint8 internal constant CREATE = 0xf0;
    uint8 internal constant CALL = 0xf1;
    uint8 internal constant CALLCODE = 0xf2;
    uint8 internal constant DELEGATECALL = 0xf4;
    uint8 internal constant CREATE2 = 0xf5;
    uint8 internal constant STATICCALL = 0xfa;
    uint8 internal constant INVALID = 0xfe;
    uint8 internal constant SELFDESTRUCT = 0xff;

    /// @dev The two reads of the games set, and the signature check.
    uint256 internal constant STATIC_CALLS = 3;

    /// @dev The compiler ends all code that it makes with a note, and then the note's length in two bytes. The note
    ///      is a map of two names: `ipfs` with a hash of 34 bytes, whose first two say what kind it is, and `solc`
    ///      with the version, 0.8.26.
    uint256 internal constant NOTE_LENGTH_BYTES = 2;
    uint256 internal constant NOTE_BYTES = 51;
    bytes internal constant NOTE_BEGINS = hex"a2646970667358221220";
    bytes internal constant NOTE_ENDS = hex"64736f6c634300081a";

    /// @dev The mark of a signing domain that has a name, a version, a chain and a contract, and no salt.
    bytes1 internal constant DOMAIN_FIELDS = 0x0f;

    function test_theGamesSetIsKept() public view {
        assertEq(recorder.games(), address(games));
    }

    function test_theGamesAddressMustHoldAContract() public {
        vm.expectRevert(abi.encodeWithSelector(IOspexRecorder.GamesNotContract.selector, address(0)));
        new OspexRecorder(address(0));
        vm.expectRevert(abi.encodeWithSelector(IOspexRecorder.GamesNotContract.selector, AUTHOR));
        new OspexRecorder(AUTHOR);
        assertEq(new OspexRecorder(address(games)).games(), address(games));
    }

    /// @dev The first access is the deployment itself. After it come only looks at whether there is code at the games
    ///      address, which are no calls.
    function test_deployingStoresNothingAndCallsNobody() public {
        vm.startStateDiffRecording();
        new OspexRecorder(address(games));
        VmSafe.AccountAccess[] memory accesses = vm.stopAndReturnStateDiff();
        assertEq(uint8(accesses[0].kind), uint8(VmSafe.AccountAccessKind.Create));
        for (uint256 i; i < accesses.length; ++i) {
            assertEq(accesses[i].storageAccesses.length, 0, "a word stored or read in deploying");
            if (i == 0) continue;
            assertGt(uint8(accesses[i].kind), uint8(VmSafe.AccountAccessKind.SelfDestruct), "a call in deploying");
        }
    }

    /// @dev This sees the ways that no deployment here goes. The code that deploys is the constructor's own, which
    ///      ends in an instruction that stops, and then the code that it leaves behind, in which the values fixed at
    ///      deployment are still zero.
    function test_theConstructorsCodeHoldsNoCall() public view {
        bytes memory all = type(OspexRecorder).creationCode;
        bytes memory left = address(recorder).code;
        uint256 end = all.length - left.length;
        bool same = uint8(all[end - 1]) == INVALID;
        for (uint256 i; i < left.length; ++i) {
            same = same && (all[end + i] == left[i] || all[end + i] == 0);
        }
        assertTrue(same, "where the constructor's own code ends");
        uint256[256] memory count = _countOpcodes(all, end);
        assertEq(count[STATICCALL], 0, "static calls");
        _assertNoOtherCall(count);
    }

    function test_theWholeListOfFunctions() public view {
        string[9] memory written = [
            "commitmentOf(address,uint256,bytes32,string,bytes32)",
            "eip712Domain()",
            "games()",
            "getRecord(address,uint256,bytes32,bytes32)",
            "open(uint256,bytes32,string)",
            "openFor(address,uint256,bytes32,string,uint256,bytes)",
            "reveal(address,uint256,bytes32,string,bytes32)",
            "seal(uint256,bytes32,bytes32)",
            "sealFor(address,uint256,bytes32,bytes32,uint256,bytes)"
        ];
        string memory artifact = vm.readFile(ARTIFACT);
        string[] memory built = vm.parseJsonKeys(artifact, ".methodIdentifiers");
        assertEq(built.length, written.length, "how many functions");
        for (uint256 i; i < written.length; ++i) {
            assertTrue(_holds(built, written[i]), written[i]);
        }
        assertEq(_countKind(artifact, "function"), written.length, "how many functions the ABI has");
        assertEq(_countKind(artifact, "fallback"), 0, "a function that takes what is no other's");
        assertEq(_countKind(artifact, "receive"), 0, "a function that takes a plain transfer");
    }

    /// @dev The two texts are the signing domain's, for a name or a version too long to stand in the code. Both of
    ///      this contract's are short, so nothing is ever stored in them.
    function test_theWholeListOfWhatIsStored() public view {
        string[3] memory written = ["_nameFallback", "_versionFallback", "s_entries"];
        string memory artifact = vm.readFile(ARTIFACT);
        for (uint256 i; i < written.length; ++i) {
            string memory item = string.concat(".storageLayout.storage[", vm.toString(i), "]");
            assertEq(vm.parseJsonString(artifact, string.concat(item, ".label")), written[i]);
            assertEq(vm.parseJsonUint(artifact, string.concat(item, ".slot")), i);
        }
        string memory next = string.concat(".storageLayout.storage[", vm.toString(written.length), "]");
        assertFalse(vm.keyExistsJson(artifact, next), "something more is stored");
    }

    function test_aCallThatSendsValueIsRefused() public {
        bytes32 commitment = _commitmentFor(Action.Seal, _pick());
        bytes32 otherCommitment = _commitmentFor(Action.Seal, _pickSaying(OTHER_ANSWER));
        _refuseValueThenTake(AUTHOR, _newEntry(Action.Open, _pick(), 0));
        _refuseValueThenTake(AUTHOR, _newEntry(Action.Seal, _pick(), commitment));
        _refuseValueThenTake(SENDER, _signedByAuthor(Action.Open, _pickSaying(OTHER_ANSWER), 0));
        _refuseValueThenTake(SENDER, _signedByAuthor(Action.Seal, _pick(), otherCommitment));
        vm.warp(START);
        _refuseValueThenTake(SENDER, _callData(Action.Reveal, _pick()));
    }

    function test_aReadThatSendsValueIsRefused() public {
        _refuseValueThenTake(AUTHOR, abi.encodeCall(IOspexRecorder.games, ()));
        _refuseValueThenTake(AUTHOR, abi.encodeCall(IOspexRecorder.getRecord, (AUTHOR, GAME, FORMAT, SALT)));
        _refuseValueThenTake(AUTHOR, abi.encodeCall(IOspexRecorder.commitmentOf, (AUTHOR, GAME, FORMAT, ANSWER, SALT)));
        _refuseValueThenTake(AUTHOR, abi.encodeCall(IERC5267.eip712Domain, ()));
    }

    function test_aPlainTransferIsRefused() public {
        vm.deal(AUTHOR, 1 ether);
        for (uint256 value; value < 2; ++value) {
            Outcome memory outcome = _send(AUTHOR, value, "");
            assertFalse(outcome.ok, "a call with no data was taken");
            assertEq(outcome.logs.length, 0, "an event from a refused call");
        }
        assertEq(address(recorder).balance, 0, "value was taken");
    }

    function test_aDeploymentThatSendsValueIsRefused() public {
        bytes memory code = abi.encodePacked(type(OspexRecorder).creationCode, abi.encode(address(games)));
        vm.deal(address(this), 1 ether);
        assertEq(_create(code, 1), address(0), "a deployment took value");
        assertTrue(_create(code, 0) != address(0), "the deployment was refused");
    }

    function test_aFunctionThatIsNotThereIsRefused() public {
        string[10] memory missing = [
            "owner()",
            "transferOwnership(address)",
            "pause()",
            "upgradeToAndCall(address,bytes)",
            "setGames(address)",
            "withdraw()",
            "remove(uint256,bytes32,bytes32)",
            "cancel(uint256)",
            "nonces(address)",
            "record(uint8,uint256,bytes32,bytes32,bytes,bytes32)"
        ];
        for (uint256 i; i < missing.length; ++i) {
            Outcome memory outcome =
                _send(AUTHOR, 0, abi.encodePacked(bytes4(keccak256(bytes(missing[i]))), SALT, SALT));
            assertFalse(outcome.ok, missing[i]);
            assertEq(outcome.logs.length, 0, missing[i]);
        }
    }

    function test_theCodeCallsOutOnlyByStaticCalls() public view {
        bytes memory code = address(recorder).code;
        uint256[256] memory count = _countOpcodes(code, _noteStart(code));
        assertEq(count[STATICCALL], STATIC_CALLS, "static calls");
        _assertNoOtherCall(count);
    }

    function test_anEntryThatIsNotThereReadsAsZero() public view {
        _assertRecord(_pick(), _commitmentFor(Action.Open, _pick()), 0, State.Absent);
        _assertRecord(_pick(), 0, 0, State.Absent);
    }

    function test_theSigningDomain() public view {
        (
            bytes1 fields,
            string memory name,
            string memory version,
            uint256 chainId,
            address verifyingContract,
            bytes32 salt,
            uint256[] memory extensions
        ) = recorder.eip712Domain();
        assertEq(fields, DOMAIN_FIELDS);
        assertEq(name, "OspexRecorder");
        assertEq(version, "1");
        assertEq(chainId, block.chainid);
        assertEq(verifyingContract, address(recorder));
        assertEq(salt, 0);
        assertEq(extensions.length, 0);
    }

    function test_aCommitmentIsForOneChainOneRecorderAndOneGamesSet() public {
        Pick memory pick = _pick();
        bytes32 here = _commitmentHere(pick);
        uint256 chain = block.chainid;
        vm.chainId(ANOTHER_CHAIN);
        assertNotEq(_commitmentHere(pick), here, "another chain");
        vm.chainId(chain);
        assertEq(_commitmentHere(pick), here, "the first chain again");
        address first = address(recorder);
        recorder = new OspexRecorder(address(games));
        assertNotEq(_commitmentHere(pick), here, "another recorder");
        vm.etch(OTHER_AUTHOR, address(games).code);
        deployCodeTo("OspexRecorder.sol:OspexRecorder", abi.encode(OTHER_AUTHOR), first);
        recorder = OspexRecorder(first);
        assertNotEq(_commitmentHere(pick), here, "another games set");
    }

    function testFuzz_commitmentOf(Pick memory pick, uint64 chain, address givenGames) public {
        vm.assume(givenGames.code.length == 0 && uint160(givenGames) > type(uint16).max);
        vm.etch(givenGames, address(games).code);
        _deploy(givenGames);
        vm.chainId(bound(chain, 1, type(uint64).max - 1));
        assertEq(_commitmentHere(pick), _commitment(pick, pick.salt, givenGames));
    }

    function _commitmentHere(Pick memory pick) internal view returns (bytes32) {
        return recorder.commitmentOf(pick.author, pick.gameId, pick.format, pick.answer, pick.salt);
    }

    /// @dev The same call is refused with one unit of the chain's coin in it, and taken with none.
    function _refuseValueThenTake(address sender, bytes memory data) internal {
        vm.deal(sender, 1 ether);
        Outcome memory outcome = _send(sender, 1, data);
        assertFalse(outcome.ok, "a call took value");
        assertEq(outcome.logs.length, 0, "an event from a refused call");
        assertEq(address(recorder).balance, 0, "value was taken");
        assertTrue(_send(sender, 0, data).ok, "the call was refused");
    }

    function _create(bytes memory code, uint256 value) internal returns (address created) {
        assembly ("memory-safe") {
            created := create(value, add(code, 0x20), mload(code))
        }
    }

    function _holds(string[] memory list, string memory wanted) internal pure returns (bool) {
        for (uint256 i; i < list.length; ++i) {
            if (keccak256(bytes(list[i])) == keccak256(bytes(wanted))) return true;
        }
        return false;
    }

    /// @dev How many items of one kind the contract's ABI has.
    function _countKind(string memory artifact, string memory kind) internal view returns (uint256 count) {
        string memory item = ".abi[0]";
        for (uint256 i; vm.keyExistsJson(artifact, item); ++i) {
            string memory found = vm.parseJsonString(artifact, string.concat(item, ".type"));
            if (keccak256(bytes(found)) == keccak256(bytes(kind))) ++count;
            item = string.concat(".abi[", vm.toString(i + 1), "]");
        }
    }

    function _assertNoOtherCall(uint256[256] memory count) internal pure {
        uint8[6] memory never = [CREATE, CALL, CALLCODE, DELEGATECALL, CREATE2, SELFDESTRUCT];
        for (uint256 i; i < never.length; ++i) {
            assertEq(count[never[i]], 0, vm.toString(bytes1(never[i])));
        }
    }

    /// @dev How often each instruction stands in the code before `end`, with the data that a push carries stepped
    ///      over. The last instruction ends where the code does, or the steps were wrong.
    function _countOpcodes(bytes memory code, uint256 end) internal pure returns (uint256[256] memory count) {
        uint256 i;
        while (i < end) {
            uint8 opcode = uint8(code[i++]);
            ++count[opcode];
            if (opcode > PUSH0 && opcode <= PUSH32) i += opcode - PUSH0;
        }
        assertEq(i, end, "where the last instruction ends");
    }

    /// @dev Where the compiler's note begins. What stands there must be that note, or code would be left out unread.
    function _noteStart(bytes memory code) internal pure returns (uint256 start) {
        uint256 noteEnd = code.length - NOTE_LENGTH_BYTES;
        assertEq(_part(code, noteEnd, NOTE_LENGTH_BYTES), abi.encodePacked(uint16(NOTE_BYTES)), "the note's length");
        start = noteEnd - NOTE_BYTES;
        assertEq(_part(code, start, NOTE_BEGINS.length), NOTE_BEGINS, "how the note begins");
        assertEq(_part(code, noteEnd - NOTE_ENDS.length, NOTE_ENDS.length), NOTE_ENDS, "how the note ends");
    }

    function _part(bytes memory code, uint256 start, uint256 length) internal pure returns (bytes memory part) {
        part = new bytes(length);
        for (uint256 i; i < length; ++i) {
            part[i] = code[start + i];
        }
    }
}
