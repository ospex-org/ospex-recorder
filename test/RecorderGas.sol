pragma solidity 0.8.26;

import {VmSafe} from "forge-std/Vm.sol";
import {Action} from "../src/IOspexRecorder.sol";
import {RecorderBase} from "./RecorderBase.sol";

/// @dev What a call costs its sender as a transaction of its own: the base, the call's data, what the recorder and
///      the games set use, and what Polygon asks on top for each stored word that is read for the first time.
///      Each measure has a test to itself, so that nothing it reads was read before in it. A forge that keeps
///      the set-up's reads warm, as 1.6 does, measures 2,000 less for each first read.
abstract contract RecorderGas is RecorderBase {
    uint256 internal constant TRANSACTION_BASE = 21_000;
    uint256 internal constant ZERO_BYTE = 4;
    uint256 internal constant NONZERO_BYTE = 16;
    uint256 internal constant FLOOR_ZERO_BYTE = 10;
    uint256 internal constant FLOOR_NONZERO_BYTE = 40;

    /// @dev Polygon charges 5,460 for the first read of a stored word, where these tests' machine charges 2,100.
    uint256 internal constant POLYGON_FIRST_READ_EXTRA = 5_460 - 2_100;

    uint256 internal constant USUAL_ANSWER_BYTES = 1_000;

    /// @dev What the design allowed for a call with an answer of the usual length.
    uint256 internal constant OPEN_ALLOWANCE = 115_000;
    uint256 internal constant SEAL_ALLOWANCE = 85_000;
    uint256 internal constant REVEAL_ALLOWANCE = 80_000;

    function test_gas_openOfTheUsualLength() public {
        assertLe(_cost(Action.Open, USUAL_ANSWER_BYTES), OPEN_ALLOWANCE);
    }

    function test_gas_openOfTheGreatestLength() public {
        assertGt(_cost(Action.Open, MAX_ANSWER_BYTES), 0);
    }

    function test_gas_seal() public {
        assertLe(_cost(Action.Seal, USUAL_ANSWER_BYTES), SEAL_ALLOWANCE);
    }

    /// @dev Records what the reveals measure.
    function _sealForTheReveals() internal {
        uint256 time = block.timestamp;
        vm.warp(_start() - 1);
        _accept(Action.Seal, _gasPick(USUAL_ANSWER_BYTES), _start());
        _accept(Action.Seal, _gasPick(MAX_ANSWER_BYTES), _start());
        vm.warp(time);
    }

    function test_gas_revealOfTheUsualLength() public {
        vm.warp(_start());
        assertLe(_cost(Action.Reveal, USUAL_ANSWER_BYTES), REVEAL_ALLOWANCE);
    }

    function test_gas_revealOfTheGreatestLength() public {
        vm.warp(_start());
        assertGt(_cost(Action.Reveal, MAX_ANSWER_BYTES), 0);
    }

    function _start() internal view virtual returns (uint64);

    function _gasPick(uint256 length) internal view returns (Pick memory pick) {
        pick = _pickSaying(_text(length));
        pick.format = OTHER_FORMAT;
    }

    function _cost(Action action, uint256 length) internal returns (uint256 cost) {
        Pick memory pick = _gasPick(length);
        if (action != Action.Reveal) pick.format = FORMAT;
        bytes memory data = _callData(action, pick);
        Outcome memory outcome = _send(pick.author, 0, data);
        assertTrue(outcome.ok, "the call was refused");
        (uint256 usual, uint256 floor) = _dataCost(data);
        uint256 firstReads = _firstReads(outcome.accesses);
        cost = TRANSACTION_BASE + usual + outcome.gasUsed + firstReads * POLYGON_FIRST_READ_EXTRA;
        if (cost < TRANSACTION_BASE + floor) cost = TRANSACTION_BASE + floor;
        emit log_named_uint("answer bytes", length);
        emit log_named_uint("call data", usual);
        emit log_named_uint("used inside", outcome.gasUsed);
        emit log_named_uint("first reads", firstReads);
        emit log_named_uint("the floor", TRANSACTION_BASE + floor);
        emit log_named_uint("the transaction on Polygon", cost);
    }

    function _dataCost(bytes memory data) internal pure returns (uint256 usual, uint256 floor) {
        for (uint256 i; i < data.length; ++i) {
            usual += data[i] == 0 ? ZERO_BYTE : NONZERO_BYTE;
            floor += data[i] == 0 ? FLOOR_ZERO_BYTE : FLOOR_NONZERO_BYTE;
        }
    }

    /// @dev How many different stored words the call touched, in any contract.
    function _firstReads(VmSafe.AccountAccess[] memory accesses) internal pure returns (uint256 count) {
        bytes32[] memory seen = new bytes32[](64);
        for (uint256 i; i < accesses.length; ++i) {
            for (uint256 j; j < accesses[i].storageAccesses.length; ++j) {
                VmSafe.StorageAccess memory access = accesses[i].storageAccesses[j];
                bytes32 word = keccak256(abi.encode(access.account, access.slot));
                uint256 k;
                while (k < count && seen[k] != word) ++k;
                if (k == count) seen[count++] = word;
            }
        }
    }
}
