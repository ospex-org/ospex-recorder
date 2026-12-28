// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IGames} from "../src/IGames.sol";
import {Action, GameRead, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {VERIFIED} from "./Constants.sol";
import {RecorderBase} from "./RecorderBase.sol";
import {MeddlingGames} from "./StandInGames.sol";

/// @dev When a new entry is let in, and when it is not. The rules are the same for an open entry and a sealed one,
///      and for one that its author sends and one that its author signs, so each way in runs all of these tests.
abstract contract NewEntryRules is RecorderBase {
    uint8 internal constant LAST_STATUS = 6;
    uint256 internal constant UNKNOWN_GAME = 784;
    string internal constant THREE_BYTE_CHARACTER = unicode"€";
    bytes internal constant COMBINING_ACUTE_ACCENT = hex"cc81";

    /// @dev No UTF-8: a byte that only continues a character, one that begins none, and a character cut short.
    bytes internal constant NO_TEXT = hex"80ffe282";

    function test_openAndSealRecordAnEntry() public {
        _accept(Action.Open, _pick(), START);
        _accept(Action.Seal, _pick(), START);
    }

    function test_anEntryIsUnderItsAuthorAndNoOneElse() public {
        address[3] memory others = [ORIGIN, SENDER, OTHER_AUTHOR];
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            Pick memory pick = _pick();
            _accept(actions[i], pick, START);
            bytes32 commitment = _commitmentFor(actions[i], pick);
            for (uint256 j; j < others.length; ++j) {
                pick.author = others[j];
                _assertRecord(pick, commitment, 0, State.Absent);
            }
        }
    }

    function test_theClock_aNewEntryEndsAtTheStart() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            vm.warp(START - 1);
            _accept(actions[i], _pick(), START);
            vm.warp(START);
            _refuse(actions[i], _pickSaying(OTHER_ANSWER), _tooLate(GAME, START));
            vm.warp(START + 1);
            _refuse(actions[i], _pickSaying(OTHER_ANSWER), _tooLate(GAME, START));
        }
    }

    function test_onlyAVerifiedGameTakesAnEntry() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            for (uint8 status; status <= LAST_STATUS; ++status) {
                if (status == VERIFIED) continue;
                _refuseAtStatus(actions[i], status);
            }
            _refuseAtStatus(actions[i], LAST_STATUS + 1);
            _refuseAtStatus(actions[i], type(uint8).max);
            games.set(GAME, VERIFIED, START);
            _accept(actions[i], _pick(), START);
        }
    }

    function test_aGameThatTheGamesSetDoesNotKnowIsRefused() public {
        Pick memory pick = _pick();
        pick.gameId = UNKNOWN_GAME;
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _refuse(actions[i], pick, _readFailed(UNKNOWN_GAME, GameRead.Status));
        }
        games.set(UNKNOWN_GAME, VERIFIED, START);
        for (uint256 i; i < actions.length; ++i) {
            _accept(actions[i], pick, START);
        }
    }

    function test_aReadThatRevertsIsNamed() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            games.refuse(true, false);
            _refuse(actions[i], _pick(), _readFailed(GAME, GameRead.Status));
            games.refuse(false, true);
            _refuse(actions[i], _pick(), _readFailed(GAME, GameRead.Start));
            games.refuse(true, true);
            _refuse(actions[i], _pick(), _readFailed(GAME, GameRead.Status));
            games.refuse(false, false);
            _accept(actions[i], _pick(), START);
        }
    }

    function test_aStartOfZeroIsTooLate() public {
        games.set(GAME, VERIFIED, 0);
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _refuse(actions[i], _pick(), _tooLate(GAME, 0));
        }
    }

    function test_aStatusThatDoesNotDecodeIsRefused() public {
        bytes[3] memory answers = [
            bytes(""), abi.encodePacked(bytes31(uint248(VERIFIED))), abi.encode(uint256(type(uint8).max) + 1 + VERIFIED)
        ];
        for (uint256 i; i < answers.length; ++i) {
            _refuseTheAnswer(IGames.getGameStatus.selector, answers[i]);
        }
    }

    function test_aStartThatDoesNotDecodeIsRefused() public {
        bytes[3] memory answers =
            [bytes(""), abi.encodePacked(bytes31(uint248(START))), abi.encode(uint256(type(uint64).max) + 1 + START)];
        for (uint256 i; i < answers.length; ++i) {
            _refuseTheAnswer(IGames.getGameStart.selector, answers[i]);
        }
    }

    function test_aGamesSetCanDoNothingInItsReads() public {
        MeddlingGames meddling = new MeddlingGames(VERIFIED, START);
        recorder = new OspexRecorder(address(meddling));
        MeddlingGames.Trick[2] memory tricks = [MeddlingGames.Trick.Writes, MeddlingGames.Trick.CallsBack];
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            for (uint256 j; j < tricks.length; ++j) {
                meddling.meddle(tricks[j], MeddlingGames.Trick.None);
                _refuse(actions[i], _pick(), _readFailed(GAME, GameRead.Status));
                meddling.meddle(MeddlingGames.Trick.None, tricks[j]);
                _refuse(actions[i], _pick(), _readFailed(GAME, GameRead.Start));
            }
            meddling.meddle(MeddlingGames.Trick.None, MeddlingGames.Trick.None);
            _accept(actions[i], _pick(), START);
        }
        assertEq(meddling.written(), 0, "a read that wrote");
    }

    function test_anyFormatButZeroIsTaken() public {
        bytes32[2] memory formats = [bytes32(uint256(1)), bytes32(type(uint256).max)];
        Pick memory pick = _pick();
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            pick.format = 0;
            _refuse(actions[i], pick, abi.encodeWithSelector(IOspexRecorder.ZeroFormat.selector));
            for (uint256 j; j < formats.length; ++j) {
                pick.format = formats[j];
                _accept(actions[i], pick, START);
            }
        }
    }

    function test_open_theAnswersLength() public {
        _refuse(Action.Open, _pickSaying(""), abi.encodeWithSelector(IOspexRecorder.EmptyAnswer.selector));
        _accept(Action.Open, _pickSaying(_text(1)), START);
        _accept(Action.Open, _pickSaying(_text(MAX_ANSWER_BYTES)), START);
        _refuse(Action.Open, _pickSaying(_text(MAX_ANSWER_BYTES + 1)), _tooLarge(MAX_ANSWER_BYTES + 1));
    }

    function test_open_theLengthIsInBytesAndNotInCharacters() public {
        uint256 characterBytes = bytes(THREE_BYTE_CHARACTER).length;
        uint256 fitting = MAX_ANSWER_BYTES / characterBytes;
        _accept(Action.Open, _pickSaying(_repeat(THREE_BYTE_CHARACTER, fitting)), START);
        _refuse(
            Action.Open,
            _pickSaying(_repeat(THREE_BYTE_CHARACTER, fitting + 1)),
            _tooLarge((fitting + 1) * characterBytes)
        );
    }

    function test_open_textsThatLookAlikeAreDifferentAnswers() public {
        string[4] memory answers = [
            unicode"é",
            string(abi.encodePacked("e", COMBINING_ACUTE_ACCENT)),
            string(abi.encodePacked(unicode"é", bytes1(0))),
            unicode"é "
        ];
        for (uint256 i; i < answers.length; ++i) {
            _accept(Action.Open, _pickSaying(answers[i]), START);
        }
    }

    function test_open_bytesThatAreNoTextAreRecordedAsTheyCame() public {
        _accept(Action.Open, _pickSaying(string(NO_TEXT)), START);
        _accept(Action.Open, _pickSaying(string(new bytes(1))), START);
    }

    function test_seal_aCommitmentOfZeroIsRefused() public {
        Outcome memory outcome = _seal(_pick(), bytes32(0));
        assertFalse(outcome.ok, "a zero commitment was sealed");
        assertEq(outcome.returned, abi.encodeWithSelector(IOspexRecorder.ZeroCommitment.selector), "the reason");
        assertEq(outcome.logs.length, 0, "an event from a refused call");
        _assertRecord(_pick(), bytes32(0), 0, State.Absent);
        assertTrue(_seal(_pick(), bytes32(uint256(1))).ok, "the smallest commitment was refused");
        _assertRecord(_pick(), bytes32(uint256(1)), START, State.Sealed);
    }

    function test_theFormIsCheckedBeforeTheKeyAndTheKeyBeforeTheGame() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _accept(actions[i], _pick(), START);
        }
        games.refuse(true, true);
        for (uint256 i; i < actions.length; ++i) {
            _refuse(actions[i], _pick(), _alreadyRecorded(_key(actions[i], _pick())));
        }
        Pick memory formless = _pickSaying("");
        _refuse(Action.Open, formless, abi.encodeWithSelector(IOspexRecorder.EmptyAnswer.selector));
        formless.format = 0;
        _refuse(Action.Open, formless, abi.encodeWithSelector(IOspexRecorder.ZeroFormat.selector));
        _refuse(Action.Seal, formless, abi.encodeWithSelector(IOspexRecorder.ZeroFormat.selector));
    }

    function test_anExactRepeatIsRefused() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _accept(actions[i], _pick(), START);
            _refuse(actions[i], _pick(), _alreadyRecorded(_key(actions[i], _pick())));
            games.set(GAME, VERIFIED, START + 1 days);
            _refuse(actions[i], _pick(), _alreadyRecorded(_key(actions[i], _pick())));
            games.set(GAME, VERIFIED, START);
        }
    }

    function test_anOpenEntryCannotBeSealedOver() public {
        _accept(Action.Open, _pick(), START);
        Pick memory sameKey = _pick();
        sameKey.salt = 0;
        _refuse(Action.Seal, sameKey, _alreadyRecorded(_key(Action.Open, _pick())));
        _assertRecord(_pick(), _commitmentFor(Action.Open, _pick()), START, State.Open);
    }

    function test_aSealOfAnOpenCommitmentHoldsItsKeyAndNeverOpens() public {
        Pick memory sameKey = _pick();
        sameKey.salt = 0;
        _accept(Action.Seal, sameKey, START);
        _refuse(Action.Open, _pick(), _alreadyRecorded(_key(Action.Open, _pick())));
        vm.warp(START);
        _refuse(Action.Reveal, sameKey, abi.encodeWithSelector(IOspexRecorder.ZeroSalt.selector));
        _assertRecord(_pick(), _commitmentFor(Action.Open, _pick()), START, State.Sealed);
    }

    function test_anyFieldThatDiffersIsAnotherEntry() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _accept(actions[i], _pick(), START);
            _accept(actions[i], _pickSaying(OTHER_ANSWER), START);
            Pick memory pick = _pick();
            pick.author = OTHER_AUTHOR;
            _accept(actions[i], pick, START);
            pick = _pick();
            pick.gameId = OTHER_GAME;
            _accept(actions[i], pick, START);
            pick = _pick();
            pick.format = OTHER_FORMAT;
            _accept(actions[i], pick, START);
        }
    }

    function test_theSameCommitmentIsAnotherEntryUnderAnyOtherField() public {
        bytes32 commitment = _commitmentFor(Action.Seal, _pick());
        Pick memory pick = _pick();
        assertTrue(_seal(pick, commitment).ok, "the first");
        pick.author = OTHER_AUTHOR;
        assertTrue(_seal(pick, commitment).ok, "another author");
        pick = _pick();
        pick.gameId = OTHER_GAME;
        assertTrue(_seal(pick, commitment).ok, "another game");
        pick = _pick();
        pick.format = OTHER_FORMAT;
        assertTrue(_seal(pick, commitment).ok, "another format");
    }

    function testFuzz_aNewEntry(Pick memory pick, uint64 start, uint64 time) public {
        _assumeWellFormed(pick);
        start = uint64(bound(start, 1, type(uint64).max));
        games.set(pick.gameId, VERIFIED, start);
        vm.warp(bound(time, 0, start - 1));
        _accept(Action.Open, pick, start);
        pick.salt = bytes32(bound(uint256(pick.salt), 1, type(uint256).max));
        _accept(Action.Seal, pick, start);
    }

    function testFuzz_aNewEntryAtTheStartOrAfter(Pick memory pick, uint64 start, uint64 time) public {
        _assumeWellFormed(pick);
        games.set(pick.gameId, VERIFIED, start);
        vm.warp(bound(time, start, type(uint64).max));
        _refuse(Action.Open, pick, _tooLate(pick.gameId, start));
        _refuse(Action.Seal, pick, _tooLate(pick.gameId, start));
    }

    function testFuzz_anAnswerOfAnyBytes(bytes memory answer) public {
        vm.assume(answer.length != 0);
        _accept(Action.Open, _pickSaying(string(answer)), START);
    }

    function _newActions() internal pure returns (Action[2] memory) {
        return [Action.Open, Action.Seal];
    }

    function _refuseAtStatus(Action action, uint8 status) internal {
        games.set(GAME, status, START);
        _refuse(action, _pick(), _notVerified(GAME, status));
    }

    /// @dev One of the two reads answers with `answer`, which is no value of its type: nothing is recorded, and
    ///      once the read answers well again the same entry is.
    function _refuseTheAnswer(bytes4 read, bytes memory answer) internal {
        Pick memory pick = _pickSaying(string(abi.encodePacked("after ", vm.toString(answer))));
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            vm.mockCall(address(games), abi.encodeWithSelector(read, GAME), answer);
            _refuse(actions[i], pick, "");
            vm.clearMockedCalls();
            _accept(actions[i], pick, START);
        }
    }

    /// @dev Seals `commitment` under the pick's author, game and format, whatever the pick's answer is.
    function _seal(Pick memory pick, bytes32 commitment) internal returns (Outcome memory) {
        return _send(_newEntrySender(pick), 0, _newEntry(Action.Seal, pick, commitment));
    }

    function _tooLarge(uint256 length) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IOspexRecorder.AnswerTooLarge.selector, length);
    }

    function _repeat(string memory unit, uint256 times) internal pure returns (string memory text) {
        for (uint256 i; i < times; ++i) {
            text = string.concat(text, unit);
        }
    }
}
