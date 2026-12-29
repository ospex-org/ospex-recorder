// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";

/// @dev The hashes in the list of the formats' vectors, worked out again with the chain's own hash. What the vectors
///      say is held by `formats/check.py`.
contract FormatVectorsTest is Test {
    string internal constant VECTORS = "formats/vectors/";
    uint256 internal constant FORMATS = 3;

    string internal listed;

    function setUp() public {
        listed = vm.readFile(string.concat(VECTORS, "vectors.json"));
    }

    function test_eachIdIsTheHashOfItsName() public view {
        string[] memory names = vm.parseJsonKeys(listed, ".formats");
        assertEq(names.length, FORMATS);
        for (uint256 i; i < names.length; ++i) {
            bytes32 id = vm.parseJsonBytes32(listed, string.concat(".formats['", names[i], "']"));
            assertEq(id, keccak256(bytes(names[i])), names[i]);
        }
    }

    function test_eachGoodVectorHasTheHashOfItsBytes() public view {
        uint256 held;
        string memory vector = ".good[0]";
        while (vm.keyExistsJson(listed, vector)) {
            string memory file = vm.parseJsonString(listed, string.concat(vector, ".file"));
            bytes32 hash = vm.parseJsonBytes32(listed, string.concat(vector, ".keccak256"));
            assertEq(keccak256(vm.readFileBinary(string.concat(VECTORS, "good/", file))), hash, file);
            vector = string.concat(".good[", vm.toString(++held), "]");
        }
        assertGt(held, 0);
    }
}
