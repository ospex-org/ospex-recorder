pragma solidity 0.8.26;

import {VmSafe} from "forge-std/Vm.sol";
import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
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
    uint8 internal constant SELFDESTRUCT = 0xff;

    /// @dev How many bytes at the end of the code hold the length of the compiler's note before them.
    uint256 internal constant NOTE_LENGTH_BYTES = 2;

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

    function test_theConstructorStoresNothing() public {
        vm.startStateDiffRecording();
        new OspexRecorder(address(games));
        VmSafe.AccountAccess[] memory accesses = vm.stopAndReturnStateDiff();
        assertEq(uint8(accesses[0].kind), uint8(VmSafe.AccountAccessKind.Create));
        for (uint256 i; i < accesses.length; ++i) {
            assertEq(accesses[i].storageAccesses.length, 0);
        }
    }

    function test_theWholeListOfFunctions() public view {
        string[6] memory written = [
            "commitmentOf(address,uint256,bytes32,string,bytes32)",
            "games()",
            "getRecord(address,uint256,bytes32,bytes32)",
            "open(uint256,bytes32,string)",
            "reveal(uint256,bytes32,string,bytes32)",
            "seal(uint256,bytes32,bytes32)"
        ];
        string[] memory built = vm.parseJsonKeys(vm.readFile(ARTIFACT), ".methodIdentifiers");
        assertEq(built.length, written.length, "how many functions");
        for (uint256 i; i < written.length; ++i) {
            assertTrue(_holds(built, written[i]), written[i]);
        }
    }

    function test_aCallThatSendsValueIsRefused() public {
        vm.deal(AUTHOR, 1 ether);
        _refuseValueThenAccept(Action.Open);
        _refuseValueThenAccept(Action.Seal);
        vm.warp(START);
        _refuseValueThenAccept(Action.Reveal);
    }

    function test_aReadThatSendsValueIsRefused() public {
        vm.deal(AUTHOR, 1 ether);
        bytes[3] memory reads = [
            abi.encodeCall(IOspexRecorder.games, ()),
            abi.encodeCall(IOspexRecorder.getRecord, (AUTHOR, GAME, FORMAT, SALT)),
            abi.encodeCall(IOspexRecorder.commitmentOf, (AUTHOR, GAME, FORMAT, ANSWER, SALT))
        ];
        for (uint256 i; i < reads.length; ++i) {
            assertFalse(_send(AUTHOR, 1, reads[i]).ok, "a read took value");
            assertTrue(_send(AUTHOR, 0, reads[i]).ok, "the read was refused");
        }
        assertEq(address(recorder).balance, 0, "value was taken");
    }

    function test_aPlainTransferIsRefused() public {
        vm.deal(AUTHOR, 1 ether);
        assertFalse(_send(AUTHOR, 1, "").ok, "a transfer was taken");
        assertFalse(_send(AUTHOR, 0, "").ok, "an empty call was taken");
        assertEq(address(recorder).balance, 0, "value was taken");
    }

    function test_aDeploymentThatSendsValueIsRefused() public {
        bytes memory code = abi.encodePacked(type(OspexRecorder).creationCode, abi.encode(address(games)));
        vm.deal(address(this), 1 ether);
        assertEq(_create(code, 1), address(0), "a deployment took value");
        assertTrue(_create(code, 0) != address(0), "the deployment was refused");
    }

    function test_aFunctionThatIsNotThereIsRefused() public {
        string[8] memory missing = [
            "owner()",
            "transferOwnership(address)",
            "pause()",
            "upgradeToAndCall(address,bytes)",
            "setGames(address)",
            "withdraw()",
            "remove(uint256,bytes32,bytes32)",
            "record(uint8,uint256,bytes32,bytes32,bytes,bytes32)"
        ];
        for (uint256 i; i < missing.length; ++i) {
            Outcome memory outcome =
                _send(AUTHOR, 0, abi.encodePacked(bytes4(keccak256(bytes(missing[i]))), SALT, SALT));
            assertFalse(outcome.ok, missing[i]);
            assertEq(outcome.logs.length, 0, missing[i]);
        }
    }

    function test_theCodeCallsOutOnlyByTwoStaticCalls() public view {
        uint256[256] memory count = _countOpcodes(address(recorder).code);
        assertEq(count[STATICCALL], 2, "static calls");
        uint8[6] memory never = [CREATE, CALL, CALLCODE, DELEGATECALL, CREATE2, SELFDESTRUCT];
        for (uint256 i; i < never.length; ++i) {
            assertEq(count[never[i]], 0, vm.toString(bytes1(never[i])));
        }
    }

    function test_anEntryThatIsNotThereReadsAsZero() public view {
        _assertRecord(_pick(), _commitmentFor(Action.Open, _pick()), 0, State.Absent);
        _assertRecord(_pick(), 0, 0, State.Absent);
    }

    /// @dev A commitment worked out with other tools for a recorder at a chosen address on Polygon.
    function test_aCommitmentWorkedOutElsewhere() public {
        address elsewhere = 0x1111111111111111111111111111111111111111;
        address gamesElsewhere = 0x2222222222222222222222222222222222222222;
        vm.etch(gamesElsewhere, address(games).code);
        deployCodeTo("OspexRecorder.sol:OspexRecorder", abi.encode(gamesElsewhere), elsewhere);
        vm.chainId(137);
        bytes32 commitment = IOspexRecorder(elsewhere)
            .commitmentOf(
                0x3333333333333333333333333333333333333333,
                GAME,
                bytes32(uint256(4)),
                unicode"Toronto −7.5 – “déjà vu”",
                bytes32(uint256(5))
            );
        assertEq(commitment, 0x26c12a6c5e9af28f25277d349a47ff302aff403d29f29450f9f62c1c19a6d754);
    }

    function testFuzz_commitmentOf(Pick memory pick, uint64 chain, address gamesAddress) public {
        vm.assume(gamesAddress.code.length == 0 && uint160(gamesAddress) > type(uint16).max);
        vm.etch(gamesAddress, address(games).code);
        recorder = new OspexRecorder(gamesAddress);
        vm.chainId(bound(chain, 1, type(uint64).max - 1));
        assertEq(
            recorder.commitmentOf(pick.author, pick.gameId, pick.format, pick.answer, pick.salt),
            _commitment(pick, pick.salt)
        );
    }

    function _refuseValueThenAccept(Action action) internal {
        Outcome memory outcome = _send(AUTHOR, 1, _callData(action, _pick()));
        assertFalse(outcome.ok, "a call took value");
        assertEq(outcome.logs.length, 0, "an event from a refused call");
        assertEq(address(recorder).balance, 0, "value was taken");
        _accept(action, _pick(), START);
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

    /// @dev How often each instruction stands in the code, with the data that a push carries stepped over and the
    ///      compiler's note at the end left out.
    function _countOpcodes(bytes memory code) internal pure returns (uint256[256] memory count) {
        uint256 noteLength = (uint256(uint8(code[code.length - NOTE_LENGTH_BYTES])) << 8) | uint8(code[code.length - 1]);
        uint256 end = code.length - NOTE_LENGTH_BYTES - noteLength;
        for (uint256 i; i < end; ++i) {
            uint8 opcode = uint8(code[i]);
            ++count[opcode];
            if (opcode > PUSH0 && opcode <= PUSH32) i += opcode - PUSH0;
        }
    }
}
