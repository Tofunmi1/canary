// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {LabTok, LabFeed} from "./base/LabTok.sol";
import {LabLend} from "./venues/LabLend.sol";
import {LabVenue} from "./venues/LabVenue.sol";
import {Day, DayReader} from "./base/LabDay.sol";

interface IAave {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 ref) external;
    function borrow(address asset, uint256 amount, uint256 mode, uint16 ref, address onBehalfOf) external;
    function getConfiguration(address asset) external view returns (uint256);
    function getReserveAToken(address asset) external view returns (address);
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
    function getUserAccountData(address u)
        external
        view
        returns (uint256 coll, uint256 debt, uint256 canBorrow, uint256 threshold, uint256 ltv, uint256 health);
}

interface IErc20 {
    function approve(address, uint256) external;
    function balanceOf(address) external view returns (uint256);
}

// the stand in lender held against the REAL Aave at the blocks the replay days start. needs LAB_FORK_URL (an archive
// rpc), skipped without it
contract LabAaveForkTest is Test {
    IAave constant AAVE = IAave(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2);
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    uint256 constant COLL = 100_000e6;

    string url;

    function setUp() public {
        url = vm.envOr("LAB_FORK_URL", string(""));
    }

    function _fork(uint256 blockNo) internal returns (bool) {
        if (bytes(url).length == 0) return false;
        vm.createSelectFork(url, blockNo);
        deal(USDC, address(this), COLL);
        IErc20(USDC).approve(address(AAVE), COLL);
        AAVE.supply(USDC, COLL, address(this), 0);
        return true;
    }

    // WETH amount worth `bps` of the collateral, at Aave's own prices
    function _wethWorth(uint256 bps) internal view returns (uint256) {
        (bool ok, bytes memory ret) = 0x54586bE62E3c3580375aE3723C145253060Ca0C2.staticcall(
            abi.encodeWithSignature("getAssetPrice(address)", WETH)
        );
        require(ok, "no price");
        uint256 price = abi.decode(ret, (uint256)); // 8 decimals, dollars
        (uint256 coll,,,,,) = AAVE.getUserAccountData(address(this));
        return (coll * bps * 1e18) / (price * 10_000);
    }

    function test_olderDay_borrowsToTheSameLimitAndInterestMatches() public {
        // day4's first block. the replay file says: usdc ltv 7500, threshold 7800
        if (!_fork(26_089_600)) return;
        (,,, uint256 threshold, uint256 ltv,) = AAVE.getUserAccountData(address(this));
        assertEq(ltv, 7500);
        assertEq(threshold, 7800);
        uint256 tooMuch = _wethWorth(7510);
        uint256 fine = _wethWorth(7490);
        vm.expectRevert();
        AAVE.borrow(WETH, tooMuch, 2, 0, address(this));
        AAVE.borrow(WETH, fine, 2, 0, address(this));

        // a day of interest: real debt against the stand in's, same rate as recorded for that day
        (, uint256 debt0,,,,) = AAVE.getUserAccountData(address(this));
        uint256 weth0 = (debt0 * 1e18) / _priceNow();
        vm.warp(vm.getBlockTimestamp() + 1 days);
        (, uint256 debt1,,,,) = AAVE.getUserAccountData(address(this));
        uint256 weth1 = (debt1 * 1e18) / _priceNow();
        uint256 realGrowth = ((weth1 - weth0) * 1e18) / weth0;
        uint256 standIn = (uint256(206) * 1e18) / (10_000 * 365); // day4: WETH borrow 2.06% a year
        console2.log("one day of interest, real vs stand in (1e18 = 100%):", realGrowth, standIn);
        assertApproxEqRel(realGrowth, standIn, 0.03e18);
    }

    // DEPOSIT side: what a day of lending really pays, and that it all comes back out
    function _supplied(address asset, address aToken, uint256 amount, uint256 aprBps) internal {
        deal(asset, address(this), amount);
        IErc20(asset).approve(address(AAVE), amount);
        AAVE.supply(asset, amount, address(this), 0);
        uint256 a = IErc20(aToken).balanceOf(address(this));
        vm.warp(vm.getBlockTimestamp() + 1 days);
        uint256 b = IErc20(aToken).balanceOf(address(this));
        uint256 real = ((b - a) * 1e18) / a;
        uint256 standIn = (aprBps * 1e18) / (10_000 * 365);
        console2.log("one day of DEPOSIT interest, real vs stand in (1e18 = 100%):", real, standIn);
        assertApproxEqRel(real, standIn, 0.03e18);
        uint256 got = AAVE.withdraw(asset, type(uint256).max, address(this));
        assertEq(got, b);
        assertGt(got, amount);
    }

    function test_depositInterestAndWithdrawMatch() public {
        string memory u = vm.envOr("LAB_FORK_URL", string(""));
        if (bytes(u).length == 0) return;
        vm.createSelectFork(u, 26_089_600); // day4s first block: supply apr usdc 5.12%, weth 1.47%
        _supplied(USDC, AAVE.getReserveAToken(USDC), 100_000e6, 512);
        _supplied(WETH, AAVE.getReserveAToken(WETH), 40e18, 147);
    }

    function _priceNow() internal view returns (uint256) {
        (, bytes memory ret) = 0x54586bE62E3c3580375aE3723C145253060Ca0C2.staticcall(
            abi.encodeWithSignature("getAssetPrice(address)", WETH)
        );
        return abi.decode(ret, (uint256));
    }

    function test_newestDay_aaveReallyWouldNotLendAgainstUsdc() public {
        if (!_fork(26_492_800)) return;
        uint256 cfg = AAVE.getConfiguration(USDC);
        assertEq(cfg & 0xffff, 0); // ltv
        assertEq((cfg >> 16) & 0xffff, 7800); // liquidation threshold
        // with ltv 0 aave doesnt even count a new deposit as collateral
        (uint256 coll,, uint256 canBorrow,,,) = AAVE.getUserAccountData(address(this));
        assertEq(coll + canBorrow, 0);
        vm.expectRevert();
        AAVE.borrow(WETH, 1e15, 2, 0, address(this));
    }
}
