// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LocalRouter, LocalPositions} from "../../script/local/LocalTrade.sol";
import {Fixture} from "../Fixture.sol";

// the website's swap and own-range contracts, against the real PoolManager and the real hook
contract LocalTradeTest is Fixture {
    LocalRouter router;
    LocalPositions positions;
    address amy = address(0xA117);
    address bob = address(0xB0B);

    function setUp() public override {
        super.setUp();
        _boot();
        router = new LocalRouter(manager, key);
        positions = new LocalPositions(manager, key);
        for (uint256 i; i < 2; ++i) {
            address u = i == 0 ? amy : bob;
            t0.mint(u, 1e24);
            t1.mint(u, 1e24);
            vm.startPrank(u);
            t0.approve(address(router), type(uint256).max);
            t1.approve(address(router), type(uint256).max);
            t0.approve(address(positions), type(uint256).max);
            t1.approve(address(positions), type(uint256).max);
            vm.stopPrank();
        }
    }

    function test_quoteIsWhatTheSwapDoes_allFourWays() public {
        for (uint256 i; i < 4; ++i) {
            bool zeroForOne = i % 2 == 0;
            int256 spec = i < 2 ? -int256(3e18) : int256(3e18);
            (uint256 qp, uint256 qg,) = router.quote(zeroForOne, spec);
            uint256 have0 = t0.balanceOf(amy);
            uint256 have1 = t1.balanceOf(amy);
            vm.prank(amy);
            (uint256 paid, uint256 got) = router.swap(zeroForOne, spec, spec < 0 ? qg : qp, block.timestamp);
            assertEq(paid, qp);
            assertEq(got, qg);
            assertEq(zeroForOne ? have0 - t0.balanceOf(amy) : have1 - t1.balanceOf(amy), paid, "left the wallet");
            assertEq(zeroForOne ? t1.balanceOf(amy) - have1 : t0.balanceOf(amy) - have0, got, "arrived");
        }
        _assertSolvent();
    }

    function test_theTradersLimitIsHeld() public {
        (uint256 paid, uint256 got,) = router.quote(true, -int256(3e18));
        vm.startPrank(amy);
        vm.expectRevert(abi.encodeWithSelector(LocalRouter.TooLittleOut.selector, got, got + 1));
        router.swap(true, -int256(3e18), got + 1, block.timestamp);
        (paid,,) = router.quote(true, int256(3e18));
        vm.expectRevert(abi.encodeWithSelector(LocalRouter.TooMuchIn.selector, paid, paid - 1));
        router.swap(true, int256(3e18), paid - 1, block.timestamp);
        vm.expectRevert(bytes4(keccak256("Expired()")));
        router.swap(true, -int256(3e18), 0, block.timestamp - 1);
        vm.stopPrank();
    }

    function test_moreThanThePoolHasIsRefused() public {
        // twice what the pool holds. chasing it, the price runs so far that v4's own number check trips first (the
        // site words both the same). PoolCantFill covers a pool whose liquidity simply ends
        vm.expectRevert(bytes4(keccak256("SafeCastOverflow()")));
        router.quote(true, int256(2e22));
    }

    function test_aPositionIsOnlyItsOwners_andEarnsFees() public {
        vm.prank(amy);
        positions.add(-600, 600, 1e21, type(uint256).max, type(uint256).max, block.timestamp);
        vm.startPrank(bob);
        vm.expectRevert(LocalPositions.NotYours.selector);
        positions.remove(-600, 600, 1, 0, 0, block.timestamp);
        vm.expectRevert(LocalPositions.NotYours.selector);
        positions.collect(-600, 600);
        vm.stopPrank();

        _volume(4, 3e18);
        uint256 have0 = t0.balanceOf(amy);
        vm.prank(amy);
        (int256 f0, int256 f1) = positions.collect(-600, 600);
        assertGt(f0 + f1, 0, "fees");
        assertEq(t0.balanceOf(amy) - have0, uint256(f0));

        vm.startPrank(amy);
        vm.expectRevert(LocalPositions.Slippage.selector);
        positions.remove(-600, 600, 1e21, 1e30, 0, block.timestamp);
        positions.remove(-600, 600, 1e21, 0, 0, block.timestamp);
        vm.stopPrank();
        assertEq(positions.held(positions.id(amy, -600, 600)), 0);
        _assertSolvent();
    }

    function test_payingMoreThanAllowedForAPositionIsRefused() public {
        vm.prank(amy);
        vm.expectRevert(LocalPositions.Slippage.selector);
        positions.add(-600, 600, 1e21, 1, 1, block.timestamp);
    }
}
