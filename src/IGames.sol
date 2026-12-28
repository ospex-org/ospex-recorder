// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title The two reads that the recorder makes of its games set
interface IGames {
    /// @notice Where a game stands: 1 unverified, 2 verified, 3 disputed, 4 scored, 5 voided, 6 released.
    ///         The recorder takes a new entry at status 2 alone, and refuses every other number.
    /// @dev Refuses an id that is not a game.
    function getGameStatus(uint256 gameId) external view returns (uint8);

    /// @notice A game's start, in seconds.
    /// @dev Refuses an id that is not a game, and a game whose start is not written yet.
    function getGameStart(uint256 gameId) external view returns (uint64);
}
