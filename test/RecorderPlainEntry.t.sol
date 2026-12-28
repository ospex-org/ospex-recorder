// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Action, State} from "../src/IOspexRecorder.sol";
import {NewEntryRules} from "./NewEntryRules.sol";
import {RecordingContract} from "./RecordingContract.sol";

/// @dev Every rule for a new entry, when its author sends it.
contract RecorderPlainEntryTest is NewEntryRules {
    function test_aContractRecordsUnderItsOwnAddress() public {
        RecordingContract caller = new RecordingContract();
        vm.prank(AUTHOR, AUTHOR);
        caller.record(recorder, GAME, FORMAT, ANSWER);
        Pick memory pick = _pick();
        _assertRecord(pick, _commitmentFor(Action.Open, pick), 0, State.Absent);
        pick.author = address(caller);
        _assertRecord(pick, _commitmentFor(Action.Open, pick), START, State.Open);
    }
}
