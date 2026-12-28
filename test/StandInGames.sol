// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IGames} from "../src/IGames.sol";
import {IOspexRecorder} from "../src/IOspexRecorder.sol";
import {UNVERIFIED} from "./Constants.sol";

/// @dev A games set whose every answer a test sets. Like the real one it refuses both reads for a game that it
///      does not know, and the start of an unverified game, which has none written.
contract StandInGames is IGames {
    struct Game {
        uint8 status;
        uint64 start;
        bool known;
    }

    error StandInRefuses(uint256 gameId);

    mapping(uint256 gameId => Game game) private s_games;
    bool public refusesStatus;
    bool public refusesStart;

    function set(uint256 gameId, uint8 status, uint64 start) external {
        s_games[gameId] = Game({status: status, start: start, known: true});
    }

    function refuse(bool status, bool start) external {
        refusesStatus = status;
        refusesStart = start;
    }

    function getGameStatus(uint256 gameId) external view returns (uint8) {
        if (refusesStatus || !s_games[gameId].known) revert StandInRefuses(gameId);
        return s_games[gameId].status;
    }

    function getGameStart(uint256 gameId) external view returns (uint64) {
        Game memory game = s_games[gameId];
        if (refusesStart || !game.known || game.status == UNVERIFIED) revert StandInRefuses(gameId);
        return game.start;
    }
}

/// @dev A games set that uses the recorder's own read to do something: in the read that a test picks it writes to
///      its storage, or it calls the recorder back. Its other read answers as an honest one does.
contract MeddlingGames {
    enum Trick {
        None,
        Writes,
        CallsBack
    }

    uint8 private immutable i_status;
    uint64 private immutable i_start;

    Trick public inStatus;
    Trick public inStart;
    uint256 public written;

    constructor(uint8 status, uint64 start) {
        i_status = status;
        i_start = start;
    }

    function meddle(Trick status, Trick start) external {
        inStatus = status;
        inStart = start;
    }

    function getGameStatus(uint256 gameId) external returns (uint8) {
        _do(inStatus, gameId);
        return i_status;
    }

    function getGameStart(uint256 gameId) external returns (uint64) {
        _do(inStart, gameId);
        return i_start;
    }

    function _do(Trick trick, uint256 gameId) private {
        if (trick == Trick.Writes) ++written;
        if (trick == Trick.CallsBack) IOspexRecorder(msg.sender).seal(gameId, "format", "commitment");
    }
}
