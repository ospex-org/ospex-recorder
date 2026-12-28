// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev A commitment and an entry's key, worked out by hand from the README's description and never by asking the
///      recorder.
library EntryHashes {
    /// @dev The Keccak-256 of `OspexRecorder.answer.v1`, worked out with another tool.
    bytes32 internal constant DOMAIN = 0x4b5c564132d18765ea281985627f24a33aad5fd5a3a800291e542a5dcd9327f9;

    /// @dev The nine words of a commitment laid end to end and hashed.
    function commitment(
        address recorder,
        address games,
        address author,
        uint256 gameId,
        bytes32 format,
        string memory answer,
        bytes32 salt
    ) internal view returns (bytes32) {
        bytes memory place = bytes.concat(DOMAIN, bytes32(block.chainid), word(recorder), word(games));
        bytes memory entry = bytes.concat(word(author), bytes32(gameId), format, keccak256(bytes(answer)), salt);
        return keccak256(bytes.concat(place, entry));
    }

    /// @dev What an entry is stored under: four words laid end to end and hashed.
    function key(address author, uint256 gameId, bytes32 format, bytes32 entryCommitment)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(bytes.concat(word(author), bytes32(gameId), format, entryCommitment));
    }

    function word(address account) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(account)));
    }
}
