// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";

/// @dev What an author signs, worked out by hand from the README's description and never by asking the recorder.
library TypedData {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes32 internal constant DOMAIN_TYPE =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 internal constant OPEN_TYPE =
        keccak256("Open(address author,uint256 gameId,bytes32 format,string answer,uint256 expiry)");
    bytes32 internal constant SEAL_TYPE =
        keccak256("Seal(address author,uint256 gameId,bytes32 format,bytes32 commitment,uint256 expiry)");
    string internal constant NAME = "OspexRecorder";
    string internal constant VERSION = "1";

    /// @dev The signature of 65 bytes that a wallet with this key gives.
    function sign(uint256 key, bytes32 signedDigest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, signedDigest);
        return abi.encodePacked(r, s, v);
    }

    /// @dev What is signed: the fields of one entry in the domain of one recorder on this chain.
    function digest(address recorder, bytes32 fields) internal view returns (bytes32) {
        return digestIn(domain(NAME, VERSION, recorder), fields);
    }

    function digestIn(bytes32 signingDomain, bytes32 fields) internal pure returns (bytes32) {
        return keccak256(bytes.concat(hex"1901", signingDomain, fields));
    }

    function domain(string memory name, string memory version, address recorder) internal view returns (bytes32) {
        return
            keccak256(
                abi.encode(DOMAIN_TYPE, keccak256(bytes(name)), keccak256(bytes(version)), block.chainid, recorder)
            );
    }

    function openFields(address author, uint256 gameId, bytes32 format, string memory answer, uint256 expiry)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(OPEN_TYPE, author, gameId, format, keccak256(bytes(answer)), expiry));
    }

    function sealFields(address author, uint256 gameId, bytes32 format, bytes32 commitment, uint256 expiry)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(SEAL_TYPE, author, gameId, format, commitment, expiry));
    }
}
