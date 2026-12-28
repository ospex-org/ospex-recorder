pragma solidity 0.8.26;

import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {RecorderBase} from "./RecorderBase.sol";

contract RecorderRevealTest is RecorderBase {
    uint8 internal constant VOIDED = 5;
    uint64 internal constant ANOTHER_CHAIN = 80_002;

    function test_aSealedEntryIsOpenedByItsAuthor() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
    }

    function test_theClock_aRevealBeginsAtTheStart() public {
        _accept(Action.Seal, _pick(), START);
        _accept(Action.Seal, _pickSaying(OTHER_ANSWER), START);
        _accept(Action.Seal, _pickSaying("a third answer"), START);
        vm.warp(START - 1);
        _refuse(Action.Reveal, _pick(), _tooEarly(START));
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        vm.warp(START + 1);
        _accept(Action.Reveal, _pickSaying(OTHER_ANSWER), START);
        vm.warp(START + 3650 days);
        _accept(Action.Reveal, _pickSaying("a third answer"), START);
    }

    function test_anyFieldThatDiffersFindsNothingSealed() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        Pick memory pick = _pick();
        pick.salt = OTHER_SALT;
        _refuseAsNotSealed(pick);
        _refuseAsNotSealed(_pickSaying(OTHER_ANSWER));
        pick = _pick();
        pick.format = OTHER_FORMAT;
        _refuseAsNotSealed(pick);
        pick.format = 0;
        _refuseAsNotSealed(pick);
        pick = _pick();
        pick.gameId = OTHER_GAME;
        _refuseAsNotSealed(pick);
        pick = _pick();
        pick.author = OTHER_AUTHOR;
        _refuseAsNotSealed(pick);
        pick.author = ORIGIN;
        _refuseAsNotSealed(pick);
        _accept(Action.Reveal, _pick(), START);
    }

    function test_aRevealOnAnotherChainFindsNothingSealed() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        uint256 snapshot = vm.snapshotState();
        vm.chainId(ANOTHER_CHAIN);
        _refuseAsNotSealed(_pick());
        assertTrue(vm.revertToState(snapshot), "the first chain again");
        _accept(Action.Reveal, _pick(), START);
    }

    function test_aCopiedCommitmentOpensForNobody() public {
        bytes32 commitment = _commitmentFor(Action.Seal, _pick());
        bytes memory seal = abi.encodeCall(IOspexRecorder.seal, (GAME, FORMAT, commitment));
        assertTrue(_send(OTHER_AUTHOR, 0, seal).ok, "the copy was refused");
        vm.warp(START);
        Pick memory copied = _pick();
        copied.author = OTHER_AUTHOR;
        _refuseAsNotSealed(copied);
        _refuseAsNotSealed(_pick());
        _assertRecord(copied, commitment, START, State.Sealed);
    }

    function test_aSecondRevealIsRefused() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        _refuseAsNotSealed(_pick());
        _refuse(Action.Seal, _pick(), _alreadyRecorded(_key(Action.Seal, _pick())));
    }

    function test_anOpenEntryIsNotRevealed() public {
        _accept(Action.Open, _pick(), START);
        vm.warp(START);
        _refuseAsNotSealed(_pick());
        Pick memory openSalt = _pick();
        openSalt.salt = 0;
        _refuse(Action.Reveal, openSalt, abi.encodeWithSelector(IOspexRecorder.ZeroSalt.selector));
        _assertRecord(_pick(), _commitmentFor(Action.Open, _pick()), START, State.Open);
    }

    function test_aSaltOfZeroOpensNothing() public {
        Pick memory pick = _pick();
        pick.salt = 0;
        _accept(Action.Seal, pick, START);
        vm.warp(START);
        _refuse(Action.Reveal, pick, abi.encodeWithSelector(IOspexRecorder.ZeroSalt.selector));
        pick.salt = bytes32(uint256(1));
        vm.warp(START - 1);
        _accept(Action.Seal, pick, START);
        vm.warp(START);
        _accept(Action.Reveal, pick, START);
    }

    function test_theAnswersLength() public {
        uint256[4] memory lengths = [0, 1, MAX_ANSWER_BYTES, MAX_ANSWER_BYTES + 1];
        for (uint256 i; i < lengths.length; ++i) {
            _accept(Action.Seal, _pickSaying(_text(lengths[i])), START);
        }
        vm.warp(START);
        _refuse(Action.Reveal, _pickSaying(""), abi.encodeWithSelector(IOspexRecorder.EmptyAnswer.selector));
        _accept(Action.Reveal, _pickSaying(_text(1)), START);
        _accept(Action.Reveal, _pickSaying(_text(MAX_ANSWER_BYTES)), START);
        _refuse(
            Action.Reveal,
            _pickSaying(_text(MAX_ANSWER_BYTES + 1)),
            abi.encodeWithSelector(IOspexRecorder.AnswerTooLarge.selector, MAX_ANSWER_BYTES + 1)
        );
    }

    function test_aRevealAsksTheGamesSetNothing() public {
        _accept(Action.Seal, _pick(), START);
        games.refuse(true, true);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
    }

    function test_theSavedStartHoldsWhateverTheGamesSetSaysLater() public {
        _accept(Action.Seal, _pick(), START);
        _accept(Action.Seal, _pickSaying(OTHER_ANSWER), START);
        games.set(GAME, VERIFIED, START - 30 minutes);
        vm.warp(START - 1);
        _refuse(Action.Reveal, _pick(), _tooEarly(START));
        games.set(GAME, VERIFIED, START + 1 days);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        games.set(GAME, VOIDED, 0);
        _accept(Action.Reveal, _pickSaying(OTHER_ANSWER), START);
    }

    function testFuzz_aSealedEntryIsOpenedOnce(Pick memory pick, uint64 start, uint64 early, uint64 late) public {
        _assumeWellFormed(pick);
        vm.assume(pick.salt != 0);
        start = uint64(bound(start, 1, type(uint64).max));
        early = uint64(bound(early, 0, start - 1));
        games.set(pick.gameId, VERIFIED, start);
        vm.warp(early);
        _accept(Action.Seal, pick, start);
        _refuse(Action.Reveal, pick, _tooEarly(start));
        vm.warp(bound(late, start, type(uint64).max));
        _accept(Action.Reveal, pick, start);
        _refuseAsNotSealed(pick);
    }

    function _refuseAsNotSealed(Pick memory pick) internal {
        _refuse(Action.Reveal, pick, _notSealed(_key(Action.Reveal, pick)));
    }
}
