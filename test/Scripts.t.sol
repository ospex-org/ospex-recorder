// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Deploy} from "../script/Deploy.s.sol";
import {ReadBack} from "../script/ReadBack.s.sol";
import {Action, GameRead, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {SCORED, VERIFIED} from "./Constants.sol";
import {RecorderBase} from "./RecorderBase.sol";

/// @dev What the two scripts refuse, and what they let through. No deployment is made here: `run` is only called
///      where it must refuse before it comes to one.
contract ScriptsTest is RecorderBase {
    Deploy internal deploy;
    ReadBack internal readBack;

    function setUp() public override {
        super.setUp();
        deploy = new Deploy();
        readBack = new ReadBack();
    }

    function test_deploy_aLiveGamePassesTheCheck() public {
        deploy.check(address(games), GAME);
    }

    function test_deploy_anAddressWithNoContractIsRefused() public {
        _refuseDeploy(AUTHOR, abi.encodeWithSelector(IOspexRecorder.GamesNotContract.selector, AUTHOR));
    }

    function test_deploy_aContractThatIsNoGamesSetIsRefused() public {
        _refuseDeploy(address(recorder), _readFailed(GAME, GameRead.Status));
    }

    function test_deploy_eachReadMustAnswer() public {
        games.refuse(true, false);
        _refuseDeploy(address(games), _readFailed(GAME, GameRead.Status));
        games.refuse(false, true);
        _refuseDeploy(address(games), _readFailed(GAME, GameRead.Start));
    }

    function test_deploy_theGameMustBeVerified() public {
        games.set(GAME, SCORED, START);
        _refuseDeploy(address(games), _notVerified(GAME, SCORED));
    }

    function test_deploy_theGameMustNotHaveStarted() public {
        vm.warp(START);
        _refuseDeploy(address(games), _tooLate(GAME, START));
    }

    function test_readBack_thisBuildPasses() public {
        _accept(Action.Open, _pick(), START);
        readBack.run(address(recorder), GAME);
    }

    function test_readBack_anAddressWithNoContractIsRefused() public {
        vm.expectRevert(abi.encodeWithSelector(ReadBack.NoCode.selector, AUTHOR));
        readBack.run(AUTHOR, GAME);
    }

    function test_readBack_otherCodeIsRefused() public {
        bytes memory code = address(recorder).code;
        bytes32 built = address(recorder).codehash;
        code[code.length - 1] ^= 0x01;
        vm.etch(address(recorder), code);
        vm.expectRevert(abi.encodeWithSelector(ReadBack.OtherCode.selector, address(recorder), keccak256(code), built));
        readBack.run(address(recorder), GAME);
    }

    function test_readBack_theGamesSetMustStillAnswer() public {
        games.refuse(false, true);
        vm.expectRevert(_readFailed(GAME, GameRead.Start));
        readBack.run(address(recorder), GAME);
    }

    function test_readBack_anEntryWhereNoneCanBeIsRefused() public {
        _refuseEntryWhereNoneCanBe(START, State.Open);
    }

    function test_readBack_aStartWithNoStateIsRefused() public {
        _refuseEntryWhereNoneCanBe(START, State.Absent);
    }

    function test_readBack_aStateWithNoStartIsRefused() public {
        _refuseEntryWhereNoneCanBe(0, State.Open);
    }

    /// @dev Neither the check nor the deployment itself goes through with this games address.
    function _refuseDeploy(address givenGames, bytes memory reason) internal {
        vm.expectRevert(reason);
        deploy.check(givenGames, GAME);
        vm.expectRevert(reason);
        deploy.run(givenGames, GAME);
    }

    /// @dev A recorder that reads this for the entry that nobody can make is refused.
    function _refuseEntryWhereNoneCanBe(uint64 start, State state) internal {
        vm.mockCall(
            address(recorder), abi.encodeCall(IOspexRecorder.getRecord, (address(0), 0, 0, 0)), abi.encode(start, state)
        );
        vm.expectRevert(abi.encodeWithSelector(ReadBack.EntryWhereNoneCanBe.selector, start, state));
        readBack.run(address(recorder), GAME);
    }
}
