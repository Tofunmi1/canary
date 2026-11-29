// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {CanaryBase} from "../src/CanaryBase.sol";
import {Fixture} from "./Fixture.sol";

contract DynFeeTest is Fixture {
    function _above(uint256 ppm) internal {
        oracle.set(uint160((uint256(SQRT_1) * ppm) / 1e6));
    }

    function test_onlyTheCorrectingSwapPaysMore() public {
        assertEq(hook.currentFee(true), 3000);
        _above(1005038); // about 1% over the pool: buying corrects
        assertApproxEqAbs(hook.currentFee(false), 5000, 100);
        assertEq(hook.currentFee(true), 3000);
        _above(1015346);
        assertEq(hook.currentFee(false), 10000); // capped
    }

    function test_badFeedMeansBase() public {
        _above(1015346);
        vm.warp(vm.getBlockTimestamp() + 3 hours);
        assertEq(hook.currentFee(false), 3000);
        oracle.setBroken(true);
        assertEq(hook.currentFee(false), 3000);
    }

    function test_shadowOnlyRecords() public {
        _above(1005038);
        _swap(false, 1e19);
        assertEq(hook.shadowVol(), 1e19);
        assertGt(hook.shadowExtra(), 0);
    }

    function test_liveNeedsADayAndOnlyTheAdmin() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(CanaryBase.NotAdmin.selector);
        hook.requestLive();
        hook.requestLive();
        vm.expectRevert(CanaryBase.NotDue.selector);
        hook.activateLive();
        vm.warp(vm.getBlockTimestamp() + 1 days);
        hook.activateLive();
        assertTrue(hook.feeLive());
        hook.setShadow();
        assertFalse(hook.feeLive());
    }
}
