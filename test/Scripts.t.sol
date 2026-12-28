// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Deploy} from "../script/Deploy.s.sol";
import {ReadBack} from "../script/ReadBack.s.sol";
import {Action, GameRead, IOspexRecorder, State} from "../src/IOspexRecorder.sol";
import {VERIFIED} from "./Constants.sol";
import {RecorderBase} from "./RecorderBase.sol";

/// @dev What the two scripts refuse, and what they let through. The deployment itself is not run here.
contract ScriptsTest is RecorderBase {
    uint8 internal constant SCORED = 4;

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
        vm.expectRevert(abi.encodeWithSelector(IOspexRecorder.GamesNotContract.selector, AUTHOR));
        deploy.check(AUTHOR, GAME);
    }

    function test_deploy_aContractThatIsNoGamesSetIsRefused() public {
        vm.expectRevert(_readFailed(GAME, GameRead.Status));
        deploy.check(address(recorder), GAME);
    }

    function test_deploy_eachReadMustAnswer() public {
        games.refuse(true, false);
        vm.expectRevert(_readFailed(GAME, GameRead.Status));
        deploy.check(address(games), GAME);
        games.refuse(false, true);
        vm.expectRevert(_readFailed(GAME, GameRead.Start));
        deploy.check(address(games), GAME);
    }

    function test_deploy_theGameMustBeLive() public {
        games.set(GAME, SCORED, START);
        vm.expectRevert(_notVerified(GAME, SCORED));
        deploy.check(address(games), GAME);
        games.set(GAME, VERIFIED, START);
        vm.warp(START);
        vm.expectRevert(_tooLate(GAME, START));
        deploy.check(address(games), GAME);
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
        vm.mockCall(
            address(recorder),
            abi.encodeCall(IOspexRecorder.getRecord, (address(0), 0, 0, 0)),
            abi.encode(START, State.Open)
        );
        vm.expectRevert(abi.encodeWithSelector(ReadBack.EntryWhereNoneCanBe.selector, START, State.Open));
        readBack.run(address(recorder), GAME);
    }
}
