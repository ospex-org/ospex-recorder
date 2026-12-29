// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Action, State} from "../src/IOspexRecorder.sol";
import {NewEntryRules} from "./NewEntryRules.sol";
import {RecordingContract} from "./RecordingContract.sol";

/// @dev Every rule for a new entry, when its author sends it.
contract RecorderPlainEntryTest is NewEntryRules {
    function test_aContractRecordsUnderItsOwnAddress() public {
        RecordingContract caller = new RecordingContract();
        Pick memory pick = _pick();
        pick.author = address(caller);
        bytes32 commitment = _commitmentFor(Action.Seal, pick);
        vm.startPrank(AUTHOR, AUTHOR);
        caller.record(recorder, GAME, FORMAT, ANSWER);
        caller.recordSealed(recorder, GAME, FORMAT, commitment);
        vm.stopPrank();
        _assertRecord(pick, _commitmentFor(Action.Open, pick), START, State.Open);
        _assertRecord(pick, commitment, START, State.Sealed);
        pick.author = AUTHOR;
        _assertRecord(pick, _commitmentFor(Action.Open, pick), 0, State.Absent);
        _assertRecord(pick, commitment, 0, State.Absent);
    }
}
