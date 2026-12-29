// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IGames} from "../src/IGames.sol";
import {Action, GameRead} from "../src/IOspexRecorder.sol";
import {POLYGON, UNVERIFIED, VERIFIED} from "./Constants.sol";
import {RecorderGas} from "./RecorderGas.sol";

/// @dev The recorder on Polygon's own games set, in this machine's memory: the chain as it stood at one block. It
///      runs when POLYGON_RPC_URL names a node that keeps old blocks, and is skipped, with the reason, when that is
///      not set. The gas tests run here too, on the games set's real reads.
contract RecorderForkTest is RecorderGas {
    address internal constant POLYGON_GAMES = 0x1b424d0dDB5C4aa4551845898093ae8D58052fD3;

    /// @dev Monday 2026-12-28 06:36:19 UTC.
    uint256 internal constant FORK_BLOCK = 99_822_831;
    bytes32 internal constant FORK_BLOCK_HASH = 0x8031f07a2e9e44606ee83a2f6cbbe8229262252490fe2333e3a81da8bddf526a;

    /// @dev What the games set says of game 782 at that block: verified, starting on Tuesday 2026-12-29 at
    ///      00:30 UTC.
    uint64 internal constant FORK_START = 1_798_504_200;

    /// @dev A game that is created at that block and has no start written.
    uint256 internal constant UNVERIFIED_GAME = 130;

    /// @dev No game of the games set has this id.
    uint256 internal constant NO_GAME = 0;

    function setUp() public override {
        string memory node = vm.envOr("POLYGON_RPC_URL", string(""));
        if (bytes(node).length == 0) {
            vm.skip(true, "POLYGON_RPC_URL is not set, so nothing ran against Polygon's games set");
            return;
        }
        _openTheFork(node);
        _deploy(POLYGON_GAMES);
        _sealForTheReveals();
    }

    function test_fork_theGameIsVerifiedAndAhead() public view {
        assertEq(block.chainid, POLYGON);
        assertEq(block.number, FORK_BLOCK);
        assertEq(IGames(POLYGON_GAMES).getGameStatus(GAME), VERIFIED);
        assertEq(IGames(POLYGON_GAMES).getGameStart(GAME), FORK_START);
        assertLt(block.timestamp, FORK_START);
    }

    function test_fork_anOpenEntryIsRecordedAndReadBack() public {
        _accept(Action.Open, _pick(), FORK_START);
        _refuse(Action.Open, _pick(), _alreadyRecorded(_key(Action.Open, _pick())));
    }

    function test_fork_aSealedEntryIsOpenedAtTheStart() public {
        _accept(Action.Seal, _pick(), FORK_START);
        _refuse(Action.Reveal, _pick(), _tooEarly(FORK_START));
        vm.warp(FORK_START);
        _refuse(Action.Seal, _pickSaying(OTHER_ANSWER), _tooLate(GAME, FORK_START));
        _accept(Action.Reveal, _pick(), FORK_START);
    }

    function test_fork_aSignedEntryIsTakenFromAnotherAccount() public {
        Pick memory pick = _pick();
        bytes memory open = _signedByAuthor(Action.Open, pick, 0);
        _acceptCall(SENDER, open, Action.Open, pick, FORK_START);
        _refuseCall(SENDER, open, Action.Open, pick, _alreadyRecorded(_key(Action.Open, pick)));
        bytes memory seal = _signedByAuthor(Action.Seal, pick, _commitmentFor(Action.Seal, pick));
        _acceptCall(SENDER, seal, Action.Seal, pick, FORK_START);
        vm.warp(FORK_START);
        _accept(Action.Reveal, pick, FORK_START);
    }

    function test_fork_aGameWithNoStartAndAnIdThatIsNoGame() public {
        Pick memory pick = _pick();
        pick.gameId = UNVERIFIED_GAME;
        _refuse(Action.Open, pick, _notVerified(UNVERIFIED_GAME, UNVERIFIED));
        pick.gameId = NO_GAME;
        _refuse(Action.Open, pick, _readFailed(NO_GAME, GameRead.Status));
    }

    function _start() internal pure override returns (uint64) {
        return FORK_START;
    }

    /// @dev Forge's own message for a node that fails carries the node's address, and a trace would print it. So
    ///      this call is left out of the trace, and its message is not passed on. No block can read its own hash, so
    ///      the number goes one up for that and back again.
    function _openTheFork(string memory node) internal {
        vm.pauseTracing();
        bool opened;
        bytes32 blockHash;
        try vm.createSelectFork(node, FORK_BLOCK) returns (uint256) {
            opened = true;
            vm.roll(FORK_BLOCK + 1);
            blockHash = blockhash(FORK_BLOCK);
            vm.roll(FORK_BLOCK);
        } catch {}
        vm.resumeTracing();
        require(opened, "the node that POLYGON_RPC_URL names did not give the block");
        require(blockHash == FORK_BLOCK_HASH, "the node that POLYGON_RPC_URL names is not one of Polygon's");
    }
}
