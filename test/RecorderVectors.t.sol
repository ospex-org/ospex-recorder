// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {POLYGON, VERIFIED} from "./Constants.sol";
import {StandInGames} from "./StandInGames.sol";
import {TypedData} from "./TypedData.sol";

/// @dev The README's example, whose every value was worked out with other tools: a recorder at a chosen address on
///      Polygon, and an author whose key is the Keccak-256 of a text that says what it is.
contract RecorderVectorsTest is Test {
    IOspexRecorder internal constant RECORDER = IOspexRecorder(0x1111111111111111111111111111111111111111);
    address internal constant GAMES = 0x2222222222222222222222222222222222222222;
    address internal constant AUTHOR = 0xF02b60DA7631B1ED43d7d98220265e1212FB3321;
    uint256 internal constant AUTHOR_KEY = uint256(keccak256("a made-up author for the recorder's tests"));
    uint256 internal constant GAME = 782;
    bytes32 internal constant FORMAT = bytes32(uint256(4));
    bytes32 internal constant SALT = bytes32(uint256(5));
    string internal constant ANSWER = unicode"Toronto −7.5 – “déjà vu”";
    uint256 internal constant EXPIRY = 1_800_000_000;

    bytes32 internal constant OPEN_COMMITMENT = 0xe320ef9c75f9cc52caa8b66336fba034293066547ba2ad9b3186aaa18fd09ddb;
    bytes32 internal constant SEALED_COMMITMENT = 0xa77b4fd348ee3d1119c30f0e5dd6e0af749b0d06c1054e618104f24d697107b3;
    bytes32 internal constant OPEN_DIGEST = 0x915d674da5dc71e7d006e9ada33a3b6a80356857c5dc6ce5ed24d5d8523d0dbd;
    bytes32 internal constant SEAL_DIGEST = 0x2e2e04b3d5fa8c278824daffceba6c273ca66c949ff021c40c17f9f987755783;
    bytes internal constant OPEN_SIGNATURE =
        hex"2fd1d219523ed50818b769bfad59a17958d9a8a11cf02776eb9bbc7a6b09001d742fa66e1fdfaeeaac27edbce0e037ded66db93a3b86d71f0b264cc3db6a22591b";
    bytes internal constant SEAL_SIGNATURE =
        hex"f19e07c0d8965273cb16c953e558f9777f8426a5eebbd18f9b095ed59954c74e114ef59a40ca2283835e9a1ee2089703c82fb2113d07683a23636e40ef5198b51b";

    function setUp() public {
        vm.chainId(POLYGON);
        vm.etch(GAMES, address(new StandInGames()).code);
        StandInGames(GAMES).set(GAME, VERIFIED, uint64(EXPIRY));
        deployCodeTo("OspexRecorder.sol:OspexRecorder", abi.encode(GAMES), address(RECORDER));
        vm.warp(EXPIRY - 1);
    }

    function test_theCommitments() public view {
        assertEq(RECORDER.commitmentOf(AUTHOR, GAME, FORMAT, ANSWER, 0), OPEN_COMMITMENT);
        assertEq(RECORDER.commitmentOf(AUTHOR, GAME, FORMAT, ANSWER, SALT), SEALED_COMMITMENT);
    }

    /// @dev These tests' own way to sign gives what the other tools gave.
    function test_theTypedDataAndItsSignatures() public view {
        assertEq(vm.addr(AUTHOR_KEY), AUTHOR);
        bytes32 openFields = TypedData.openFields(AUTHOR, GAME, FORMAT, ANSWER, EXPIRY);
        bytes32 sealFields = TypedData.sealFields(AUTHOR, GAME, FORMAT, SEALED_COMMITMENT, EXPIRY);
        assertEq(TypedData.digest(address(RECORDER), openFields), OPEN_DIGEST);
        assertEq(TypedData.digest(address(RECORDER), sealFields), SEAL_DIGEST);
        assertEq(TypedData.sign(AUTHOR_KEY, OPEN_DIGEST), OPEN_SIGNATURE);
        assertEq(TypedData.sign(AUTHOR_KEY, SEAL_DIGEST), SEAL_SIGNATURE);
    }

    function test_theSignedOpenEntryIsTaken() public {
        assertEq(RECORDER.openFor(AUTHOR, GAME, FORMAT, ANSWER, EXPIRY, OPEN_SIGNATURE), OPEN_COMMITMENT);
        _assertState(OPEN_COMMITMENT, State.Open);
    }

    function test_theSignedSealIsTakenAndOpened() public {
        RECORDER.sealFor(AUTHOR, GAME, FORMAT, SEALED_COMMITMENT, EXPIRY, SEAL_SIGNATURE);
        _assertState(SEALED_COMMITMENT, State.Sealed);
        vm.warp(EXPIRY);
        RECORDER.reveal(AUTHOR, GAME, FORMAT, ANSWER, SALT);
        _assertState(SEALED_COMMITMENT, State.Opened);
    }

    function _assertState(bytes32 commitment, State expected) internal view {
        (uint64 start, State state) = RECORDER.getRecord(AUTHOR, GAME, FORMAT, commitment);
        assertEq(start, EXPIRY);
        assertEq(uint8(state), uint8(expected));
    }
}
