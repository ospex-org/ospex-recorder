// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IOspexRecorder} from "../src/IOspexRecorder.sol";

/// @dev A contract that records for itself when anyone asks it to. As a contract wallet does, it answers for
///      signatures, and it says yes to every one of them.
contract RecordingContract {
    function record(IOspexRecorder recorder, uint256 gameId, bytes32 format, string calldata answer) external {
        recorder.open(gameId, format, answer);
    }

    function recordSealed(IOspexRecorder recorder, uint256 gameId, bytes32 format, bytes32 commitment) external {
        recorder.seal(gameId, format, commitment);
    }

    function isValidSignature(bytes32, bytes calldata) external pure returns (bytes4) {
        return this.isValidSignature.selector;
    }
}
