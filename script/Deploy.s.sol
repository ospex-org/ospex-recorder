// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/console2.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {Rehearsal} from "./Rehearsal.sol";

/// @title Puts a recorder on a chain
/// @notice The games address is fixed in it for good, so it is rehearsed first with a game that is live.
contract Deploy is Rehearsal {
    /// @param games The games set that the recorder will read.
    /// @param liveGameId A game of it that is verified and has not started.
    function run(address games, uint256 liveGameId) external returns (OspexRecorder recorder) {
        check(games, liveGameId);
        vm.startBroadcast();
        recorder = new OspexRecorder(games);
        vm.stopBroadcast();
    }

    /// @notice All that `run` does before it sends anything. It ends in the recorder's own error unless the games
    ///         address holds a contract that answers both reads for that game, verified and still ahead.
    function check(address games, uint256 liveGameId) public {
        _rehearse(games, liveGameId);
        console2.log("The games address:", games);
        console2.log("It answers both reads for a live game:", liveGameId);
        console2.log("That does not show that it is the Ospex games set. Hold the address against its source first.");
    }
}
