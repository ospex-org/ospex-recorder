// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";

/// @dev What both scripts ask of a games address before they trust it.
abstract contract Rehearsal is Script {
    /// @dev What the rehearsal records, in its own recorder and nowhere else.
    bytes32 private constant FORMAT = "rehearsal";
    string private constant ANSWER = "rehearsal";

    /// @dev Builds a recorder on `games` in the script's own memory and has it take an open entry for
    ///      `liveGameId`. Nothing of it reaches a chain. It goes through only when `games` holds a contract, answers
    ///      both reads for that game, and says that the game is verified and has not started; otherwise it ends in
    ///      the recorder's own error.
    function _rehearse(address games, uint256 liveGameId) internal returns (OspexRecorder rehearsed) {
        rehearsed = new OspexRecorder(games);
        rehearsed.open(liveGameId, FORMAT, ANSWER);
    }
}
