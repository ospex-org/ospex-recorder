// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {RecorderGas} from "./RecorderGas.sol";

/// @dev The costs against the stand-in, which reads less than Polygon's games set does: the fork's test has those.
contract RecorderGasTest is RecorderGas {
    function setUp() public override {
        super.setUp();
        _sealForTheReveals();
    }

    function _start() internal pure override returns (uint64) {
        return START;
    }
}
