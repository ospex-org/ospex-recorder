pragma solidity 0.8.26;

import {console2} from "forge-std/console2.sol";
import {IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {Rehearsal} from "./Rehearsal.sol";

/// @title Reads a recorder on a chain and holds it against this build
/// @notice It sends nothing.
contract ReadBack is Rehearsal {
    /// @notice There is no contract at the recorder's address.
    error NoCode(address recorder);

    /// @notice The code there is not what this build makes for the same games address.
    error OtherCode(address recorder, bytes32 there, bytes32 built);

    /// @notice An entry that cannot exist was read as if it did.
    error EntryWhereNoneCanBe(uint64 start, State state);

    /// @param recorder The recorder's address.
    /// @param liveGameId A game of its games set that is verified and has not started.
    function run(address recorder, uint256 liveGameId) external {
        if (recorder.code.length == 0) revert NoCode(recorder);
        address games = IOspexRecorder(recorder).games();
        OspexRecorder built = _rehearse(games, liveGameId);
        if (recorder.codehash != address(built).codehash) {
            revert OtherCode(recorder, recorder.codehash, address(built).codehash);
        }
        (uint64 start, State state) = IOspexRecorder(recorder).getRecord(address(0), 0, 0, 0);
        if (start != 0 || state != State.Absent) revert EntryWhereNoneCanBe(start, state);
        console2.log("The recorder:", recorder);
        console2.log("Its games set:", games);
        console2.log("Its code is this build's. Its games set took a rehearsed entry for game", liveGameId);
        console2.log("An entry that is not there reads as absent.");
    }
}
