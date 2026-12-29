// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Action, State} from "../src/IOspexRecorder.sol";
import {OspexRecorder} from "../src/OspexRecorder.sol";
import {ANOTHER_CHAIN, VERIFIED} from "./Constants.sol";
import {NewEntryRules} from "./NewEntryRules.sol";
import {RecordingContract} from "./RecordingContract.sol";
import {TypedData} from "./TypedData.sol";

/// @dev Every rule for a new entry, when its author signs it and another account sends it; and what a signature is
///      good for.
contract RecorderSignedEntryTest is NewEntryRules {
    /// @dev The number of points of the curve that keys are made on: a key is above zero and below it.
    uint256 internal constant CURVE_ORDER = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141;

    /// @dev The two values that a signature's last byte can have.
    uint8 internal constant EVEN = 27;
    uint8 internal constant ODD = 28;

    /// @dev What the code of a plain key's account begins with once the account has lent itself to a contract.
    bytes3 internal constant DELEGATED = 0xef0100;

    uint256 internal constant SIGNATURE_BYTES = 65;

    /// @dev Where a signature of 64 bytes keeps what the longer one says in its last byte: the top bit of `s`.
    uint256 internal constant SHORT_PARITY_BIT = 255;

    /// @dev How many fields an author signs.
    uint256 internal constant FIELDS = 5;

    function test_theExpiryIsTheFirstSecondTooLate() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            uint256 time = block.timestamp;
            uint256 expiry = time + SIGNATURE_LIFE;
            bytes memory data = _signed(actions[i], _pick(), expiry);
            bytes memory other = _signed(actions[i], _pickSaying(OTHER_ANSWER), expiry);
            vm.warp(expiry);
            _refuseCall(SENDER, other, actions[i], _pickSaying(OTHER_ANSWER), _expired(expiry));
            vm.warp(expiry + 1);
            _refuseCall(SENDER, other, actions[i], _pickSaying(OTHER_ANSWER), _expired(expiry));
            vm.warp(expiry - 1);
            _acceptCall(SENDER, data, actions[i], _pick(), START);
            vm.warp(time);
        }
    }

    function test_theStartOutranksTheExpiry() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes memory data = _signed(actions[i], _pick(), type(uint256).max);
            vm.warp(START);
            _refuseCall(SENDER, data, actions[i], _pick(), _tooLate(GAME, START));
            vm.warp(START - 1);
            _acceptCall(SENDER, data, actions[i], _pick(), START);
        }
    }

    function test_theExpiryThenTheSignatureThenTheKey() public {
        uint256 expiry = block.timestamp;
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _accept(actions[i], _pick(), START);
            bytes32 commitment = _commitmentFor(actions[i], _pick());
            bytes memory data = _signedCall(actions[i], _pick(), commitment, expiry, "");
            _refuseCall(SENDER, data, actions[i], _pick(), _expired(expiry));
            data = _signedCall(actions[i], _pick(), commitment, expiry + 1, "");
            _refuseCall(SENDER, data, actions[i], _pick(), _notSigned(AUTHOR));
        }
    }

    function test_theFormIsNamedBeforeTheExpiry() public {
        Formless[5] memory wrong = _formless();
        for (uint256 i; i < wrong.length; ++i) {
            _refuseFormlessSignedBy(AUTHOR, wrong[i], block.timestamp);
        }
    }

    function test_theFormIsNamedBeforeTheSignature() public {
        Formless[5] memory wrong = _formless();
        for (uint256 i; i < wrong.length; ++i) {
            _refuseFormlessSignedBy(OTHER_AUTHOR, wrong[i], _expiry());
        }
    }

    function test_anotherKeysSignatureIsRefused() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes memory signature = _signature(OTHER_AUTHOR, actions[i], _pick(), _expiry());
            _refuseSignature(actions[i], _pick(), _expiry(), signature);
            _accept(actions[i], _pick(), START);
        }
    }

    function test_aSignatureOverAnyOtherFieldIsRefused() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            for (uint256 field; field < FIELDS; ++field) {
                (Pick memory other, bytes32 commitment, uint256 expiry) = _with(field, actions[i], _pick(), _expiry());
                bytes memory signature = TypedData.sign(s_keys[AUTHOR], _digest(actions[i], other, commitment, expiry));
                _refuseSignature(actions[i], _pick(), _expiry(), signature);
            }
            _accept(actions[i], _pick(), START);
        }
    }

    /// @dev The author's own key over the right fields, but in another name, in another version, as a wallet signs a
    ///      plain message, and with no domain at all.
    function test_aSignatureInAnotherDomainOrInNoneIsRefused() public {
        address at = address(recorder);
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes32 commitment = _commitmentFor(actions[i], _pick());
            bytes32 fields = _fields(actions[i], _pick(), commitment, _expiry());
            bytes32 right = _digest(actions[i], _pick(), commitment, _expiry());
            bytes32[4] memory wrong = [
                TypedData.digestIn(TypedData.domain("Ospex", TypedData.VERSION, at), fields),
                TypedData.digestIn(TypedData.domain(TypedData.NAME, "2", at), fields),
                keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", right)),
                fields
            ];
            for (uint256 j; j < wrong.length; ++j) {
                _refuseSignature(actions[i], _pick(), _expiry(), TypedData.sign(s_keys[AUTHOR], wrong[j]));
            }
            _accept(actions[i], _pick(), START);
        }
    }

    /// @dev The two kinds are laid out alike, so a seal's commitment can be the very word that stands for an open
    ///      entry's answer. Only the name of the kind is then left to tell them apart.
    function test_aSignatureForOneKindIsNoneForTheOther() public {
        Pick memory pick = _pick();
        bytes32 answerHash = keccak256(bytes(pick.answer));
        uint256 expiry = _expiry();
        bytes memory forOpen = TypedData.sign(s_keys[AUTHOR], _digest(Action.Open, pick, 0, expiry));
        bytes memory forSeal = TypedData.sign(s_keys[AUTHOR], _digest(Action.Seal, pick, answerHash, expiry));
        _refuseSignature(Action.Open, pick, expiry, forSeal);
        bytes memory seal = _signedCall(Action.Seal, pick, answerHash, expiry, forOpen);
        _refuseUnder(answerHash, SENDER, seal, pick, _notSigned(AUTHOR));
        _acceptCall(SENDER, _signedCall(Action.Open, pick, 0, expiry, forOpen), Action.Open, pick, START);
        seal = _signedCall(Action.Seal, pick, answerHash, expiry, forSeal);
        _acceptUnder(answerHash, SENDER, seal, Action.Seal, pick, START);
    }

    function test_aSignatureIsForOneRecorder() public {
        OspexRecorder first = recorder;
        OspexRecorder second = new OspexRecorder(address(games));
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes32 commitment = _commitmentFor(actions[i], _pick());
            bytes memory data = _newEntry(actions[i], _pick(), commitment);
            recorder = second;
            _refuseCall(SENDER, data, actions[i], _pick(), _notSigned(AUTHOR));
            recorder = first;
            _acceptCall(SENDER, data, actions[i], _pick(), START);
        }
    }

    function test_aSignatureIsForOneChain() public {
        uint256 chain = block.chainid;
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes memory data = _callData(actions[i], _pick());
            vm.chainId(ANOTHER_CHAIN);
            _refuseCall(SENDER, data, actions[i], _pick(), _notSigned(AUTHOR));
            _accept(actions[i], _pick(), START);
            vm.chainId(chain);
            _acceptCall(SENDER, data, actions[i], _pick(), START);
        }
    }

    function test_aSignedEntryIsTakenOnceAndFromAnyone() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes memory data = _callData(actions[i], _pick());
            _acceptCall(OTHER_AUTHOR, data, actions[i], _pick(), START);
            _refuseCall(OTHER_AUTHOR, data, actions[i], _pick(), _alreadyRecorded(_key(actions[i], _pick())));
            _refuseCall(SENDER, data, actions[i], _pick(), _alreadyRecorded(_key(actions[i], _pick())));
        }
    }

    function test_theTwoWaysInMakeOneAndTheSameEntry() public {
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes32 key = _key(actions[i], _pick());
            bytes memory plain = _plainCall(actions[i], _pick());
            bytes memory signed = _callData(actions[i], _pick());
            uint256 snapshot = vm.snapshotState();
            _acceptCall(AUTHOR, plain, actions[i], _pick(), START);
            _refuseCall(SENDER, signed, actions[i], _pick(), _alreadyRecorded(key));
            assertTrue(vm.revertToState(snapshot), "neither sent");
            _acceptCall(SENDER, signed, actions[i], _pick(), START);
            _refuseCall(AUTHOR, plain, actions[i], _pick(), _alreadyRecorded(key));
        }
    }

    function test_theOtherSpellingsOfASignatureAreRefused() public {
        uint256 expiry = _expiry();
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes32 digest = _digest(actions[i], _pick(), _commitmentFor(actions[i], _pick()), expiry);
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(s_keys[AUTHOR], digest);
            uint8 twinV = v == EVEN ? ODD : EVEN;
            bytes32 twinS = bytes32(CURVE_ORDER - uint256(s));
            assertEq(ecrecover(digest, twinV, r, twinS), AUTHOR, "the twin is good to the chain's own check");
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, twinS, twinV));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, s, v - EVEN));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, s, ODD + 1));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, s, twinV));
            bytes32 shortS = bytes32(uint256(s) | (uint256(v - EVEN) << SHORT_PARITY_BIT));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, shortS));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, s, v, bytes1(0)));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, s, v, r, s, v));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(v));
            _refuseSignature(actions[i], _pick(), expiry, "");
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(bytes32(0), s, v));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(r, bytes32(0), v));
            _refuseSignature(actions[i], _pick(), expiry, abi.encodePacked(CURVE_ORDER, s, v));
            _acceptCall(
                SENDER,
                _signedCall(
                    actions[i], _pick(), _commitmentFor(actions[i], _pick()), expiry, abi.encodePacked(r, s, v)
                ),
                actions[i],
                _pick(),
                START
            );
        }
    }

    /// @dev The chain's own check answers zero for a signature that is none, and the library does for one whose `s`
    ///      is in the upper half. So these would be good for an author of zero if the check's error were not looked
    ///      at.
    function test_anAuthorOfZeroIsRefused() public {
        Pick memory pick = _pick();
        pick.author = address(0);
        bytes[4] memory signatures = [
            bytes(""),
            new bytes(SIGNATURE_BYTES),
            abi.encodePacked(new bytes(SIGNATURE_BYTES - 1), EVEN),
            abi.encodePacked(SALT, CURVE_ORDER - 1, EVEN)
        ];
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            for (uint256 j; j < signatures.length; ++j) {
                _refuseSignature(actions[i], pick, _expiry(), signatures[j]);
            }
        }
    }

    /// @dev A signature by its owner's key is not one of the contract's address, and the contract would say yes to
    ///      anything if it were asked.
    function test_aContractIsNotAskedAndRecordsForItself() public {
        RecordingContract author = new RecordingContract();
        Pick memory pick = _pick();
        pick.author = address(author);
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _refuseSignature(actions[i], pick, _expiry(), _signature(AUTHOR, actions[i], pick, _expiry()));
            _refuseSignature(actions[i], pick, _expiry(), "");
        }
        bytes32 commitment = _commitmentFor(Action.Seal, pick);
        author.record(recorder, GAME, FORMAT, ANSWER);
        author.recordSealed(recorder, GAME, FORMAT, commitment);
        _assertRecord(pick, _commitmentFor(Action.Open, pick), START, State.Open);
        _assertRecord(pick, commitment, START, State.Sealed);
    }

    function test_anAccountWithDelegatedCodeStillSignsWithItsKey() public {
        vm.etch(AUTHOR, abi.encodePacked(DELEGATED, address(new RecordingContract())));
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            _refuseSignature(actions[i], _pick(), _expiry(), "");
            _accept(actions[i], _pick(), START);
        }
    }

    function test_aSignedSealIsOpenedLikeAnyOther() public {
        _accept(Action.Seal, _pick(), START);
        vm.warp(START);
        _accept(Action.Reveal, _pick(), START);
        _refuse(Action.Reveal, _pick(), _notSealed(_key(Action.Reveal, _pick())));
    }

    function testFuzz_onlyWhatWasSignedIsTaken(Pick memory pick, uint256 life, uint256 field) public {
        _assumeWellFormed(pick);
        vm.assume(pick.salt != 0);
        games.set(pick.gameId, VERIFIED, START);
        uint256 expiry = block.timestamp + bound(life, 1, type(uint64).max);
        Action[2] memory actions = _newActions();
        for (uint256 i; i < actions.length; ++i) {
            bytes memory signature = _signature(pick.author, actions[i], pick, expiry);
            (Pick memory changed, bytes32 commitment, uint256 changedExpiry) =
                _with(field % FIELDS, actions[i], pick, expiry);
            bytes memory data = _signedCall(actions[i], changed, commitment, changedExpiry, signature);
            _refuseUnder(commitment, SENDER, data, changed, _notSigned(changed.author));
            _acceptCall(SENDER, _signed(actions[i], pick, expiry), actions[i], pick, START);
        }
    }

    function _newEntry(Action action, Pick memory pick, bytes32 commitment)
        internal
        view
        override
        returns (bytes memory)
    {
        return _signedByAuthor(action, pick, commitment);
    }

    function _newEntrySender(Pick memory) internal view override returns (address) {
        return SENDER;
    }

    /// @dev Gives the fuzzer's author a key, and so another address.
    function _assumeWellFormed(Pick memory pick) internal override {
        super._assumeWellFormed(pick);
        uint256 key = bound(uint256(keccak256(abi.encode(pick.author))), 1, CURVE_ORDER - 1);
        pick.author = vm.addr(key);
        s_keys[pick.author] = key;
    }

    function _expiry() internal view returns (uint256) {
        return block.timestamp + SIGNATURE_LIFE;
    }

    function _plainCall(Action action, Pick memory pick) internal view returns (bytes memory) {
        return super._newEntry(action, pick, _commitmentFor(action, pick));
    }

    function _signature(address signer, Action action, Pick memory pick, uint256 expiry)
        internal
        view
        returns (bytes memory)
    {
        return TypedData.sign(s_keys[signer], _digest(action, pick, _commitmentFor(action, pick), expiry));
    }

    function _signed(Action action, Pick memory pick, uint256 expiry) internal view returns (bytes memory) {
        bytes memory signature = _signature(pick.author, action, pick, expiry);
        return _signedCall(action, pick, _commitmentFor(action, pick), expiry, signature);
    }

    /// @dev This signature is not the author's for this entry.
    function _refuseSignature(Action action, Pick memory pick, uint256 expiry, bytes memory signature) internal {
        bytes memory data = _signedCall(action, pick, _commitmentFor(action, pick), expiry, signature);
        _refuseCall(SENDER, data, action, pick, _notSigned(pick.author));
    }

    /// @dev An entry of this form, signed over what it holds, is refused by the name of what is wrong with its form.
    function _refuseFormlessSignedBy(address signer, Formless memory wrong, uint256 expiry) internal {
        bytes32 digest = _digest(wrong.action, wrong.pick, wrong.commitment, expiry);
        bytes memory signature = TypedData.sign(s_keys[signer], digest);
        bytes memory data = _signedCall(wrong.action, wrong.pick, wrong.commitment, expiry, signature);
        _refuseUnder(wrong.commitment, SENDER, data, wrong.pick, wrong.reason);
    }

    /// @dev The same entry and expiry with one of the signed fields changed, and that one alone. The fourth field is
    ///      a sealed entry's commitment and an open one's answer. The commitment is the one that the call would record
    ///      under: for an open entry always that of the changed entry, and for a sealed one that of the unchanged
    ///      entry, but for the fourth field.
    function _with(uint256 field, Action action, Pick memory pick, uint256 expiry)
        internal
        view
        returns (Pick memory changed, bytes32 commitment, uint256 changedExpiry)
    {
        changed = Pick(pick.author, pick.gameId, pick.format, pick.answer, pick.salt);
        commitment = _commitmentFor(action, pick);
        changedExpiry = expiry;
        if (field == 0) {
            changed.author = pick.author == OTHER_AUTHOR ? AUTHOR : OTHER_AUTHOR;
        } else if (field == 1) {
            changed.gameId = pick.gameId ^ 1;
        } else if (field == 2) {
            changed.format = pick.format == OTHER_FORMAT ? FORMAT : OTHER_FORMAT;
        } else if (field == 3) {
            changed.answer = keccak256(bytes(pick.answer)) == keccak256(bytes(OTHER_ANSWER)) ? ANSWER : OTHER_ANSWER;
            commitment = _commitmentFor(action, changed);
        } else {
            changedExpiry = expiry + 1;
        }
        if (action == Action.Open) commitment = _commitmentFor(action, changed);
    }
}
