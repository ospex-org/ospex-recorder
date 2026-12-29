// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Action, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {ANOTHER_CHAIN, VERIFIED} from "./Constants.sol";
import {RecorderBase} from "./RecorderBase.sol";

/// @dev The reveals here are sent by an account that is no author, but where a test says otherwise.
contract RecorderRevealTest is RecorderBase {
    uint8 internal constant VOIDED = 5;
    string internal constant TWO_BYTE_CHARACTER = unicode"é";

    function test_anyoneWhoHoldsTheAnswerAndTheSaltOpensASealedEntry() public {
        address[3] memory senders = [AUTHOR, SENDER, OTHER_AUTHOR];
        string[3] memory answers = [ANSWER, OTHER_ANSWER, "a third answer"];
        for (uint256 i; i < senders.length; ++i) {
            _accept(Action.Seal, _pickSaying(answers[i]), START);
        }
        vm.warp(START);
        for (uint256 i; i < senders.length; ++i) {
            Pick memory pick = _pickSaying(answers[i]);
            _acceptCall(senders[i], _callData(Action.Reveal, pick), Action.Reveal, pick, START);
        }
    }

    function test_theClock_aRevealBeginsAtTheStart() public {
        _accept(Action.Seal, _pick(), START);
        _accept(Action.Seal, _pickSaying(OTHER_ANSWER), START);
        vm.warp(START - 1);
        _refuse(Action.Reveal, _pick(), _tooEarly(START));
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        vm.warp(START + 1);
        _accept(Action.Reveal, _pickSaying(OTHER_ANSWER), START);
    }

    function test_aRevealYearsAfterTheStartIsTaken() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START + 3650 days);
        _accept(Action.Reveal, _pick(), START);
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
        address[4] memory others = [OTHER_AUTHOR, SENDER, ORIGIN, address(0)];
        for (uint256 i; i < others.length; ++i) {
            pick = _pick();
            pick.author = others[i];
            _refuseAsNotSealed(pick);
        }
        _accept(Action.Reveal, _pick(), START);
    }

    function test_ofTwoSealedEntriesOnlyItsOwnIsOpened() public {
        Pick memory second = _pickSaying(OTHER_ANSWER);
        second.salt = OTHER_SALT;
        _accept(Action.Seal, _pick(), START);
        _accept(Action.Seal, second, START);
        vm.warp(START);
        _accept(Action.Reveal, second, START);
        _assertRecord(_pick(), _commitmentFor(Action.Seal, _pick()), START, State.Sealed);
        second.salt = SALT;
        _refuseAsNotSealed(second);
        _accept(Action.Reveal, _pick(), START);
    }

    function test_aRevealOnAnotherChainFindsNothingSealed() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        uint256 chain = block.chainid;
        vm.chainId(ANOTHER_CHAIN);
        _refuseAsNotSealed(_pick());
        vm.chainId(chain);
        _accept(Action.Reveal, _pick(), START);
    }

    function test_aCopiedCommitmentOpensForNobody() public {
        bytes32 commitment = _commitmentFor(Action.Seal, _pick());
        Pick memory copied = _pick();
        copied.author = OTHER_AUTHOR;
        bytes memory seal = _newEntry(Action.Seal, copied, commitment);
        _acceptUnder(commitment, OTHER_AUTHOR, seal, Action.Seal, copied, START);
        vm.warp(START);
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

    /// @dev With any salt but its own zero, a reveal finds nothing; with zero it is refused for that, before any
    ///      entry is looked up. So an open entry never comes as far as the check that an entry is sealed.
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
        pick.salt = bytes32(uint256(1));
        _accept(Action.Seal, pick, START);
        vm.warp(START);
        pick.salt = 0;
        _refuse(Action.Reveal, pick, abi.encodeWithSelector(IOspexRecorder.ZeroSalt.selector));
        pick.salt = bytes32(uint256(1));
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

    function test_anAnswerThatIsNoTextIsOpened() public {
        _sealThenOpen(string(NO_TEXT));
    }

    function test_anAnswerWithAZeroByteIsOpened() public {
        _sealThenOpen(string(abi.encodePacked("a", bytes1(0), "b")));
    }

    function test_theLongestAnswerInCharactersOfSeveralBytesIsOpened() public {
        string memory answer = _repeat(TWO_BYTE_CHARACTER, MAX_ANSWER_BYTES / bytes(TWO_BYTE_CHARACTER).length);
        assertEq(bytes(answer).length, MAX_ANSWER_BYTES);
        _sealThenOpen(answer);
    }

    /// @dev Two things are wrong with each of these, and it is the first check's name that is given. For the last one
    ///      the clock is set back, as no chain's is: an entry is only ever opened at its start or after it.
    function test_ofTwoFaultsTheFirstIsNamed() public {
        Pick memory pick = _pickSaying("");
        pick.salt = 0;
        _refuse(Action.Reveal, pick, abi.encodeWithSelector(IOspexRecorder.EmptyAnswer.selector));
        pick.answer = _text(MAX_ANSWER_BYTES + 1);
        _refuse(
            Action.Reveal, pick, abi.encodeWithSelector(IOspexRecorder.AnswerTooLarge.selector, MAX_ANSWER_BYTES + 1)
        );
        pick.answer = ANSWER;
        _refuse(Action.Reveal, pick, abi.encodeWithSelector(IOspexRecorder.ZeroSalt.selector));
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        vm.warp(START - 1);
        _refuseAsNotSealed(_pick());
    }

    /// @dev That it passes while the games set refuses does not show it: a read that is made and ignored would pass
    ///      too. So `_accept` and `_refuse` hold every reveal to no call out at all.
    function test_aRevealCallsNobody() public {
        _accept(Action.Seal, _pick(), START);
        games.refuse(true, true);
        _refuse(Action.Reveal, _pick(), _tooEarly(START));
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

    function _sealThenOpen(string memory answer) internal {
        _accept(Action.Seal, _pickSaying(answer), START);
        vm.warp(START);
        _accept(Action.Reveal, _pickSaying(answer), START);
    }

    function _refuseAsNotSealed(Pick memory pick) internal {
        _refuse(Action.Reveal, pick, _notSealed(_key(Action.Reveal, pick)));
    }
}
