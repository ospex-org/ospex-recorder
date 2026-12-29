// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Three of the games set's numbers for where a game stands. Only a verified one admits an entry.
uint8 constant UNVERIFIED = 1;
uint8 constant VERIFIED = 2;
uint8 constant SCORED = 4;

uint256 constant POLYGON = 137;

/// @dev A chain that no test starts on.
uint256 constant ANOTHER_CHAIN = 80_002;
