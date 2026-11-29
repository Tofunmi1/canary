// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {ChainlinkRefOracle, IAggregatorV3} from "../src/oracle/ChainlinkRefOracle.sol";

contract MockFeed is IAggregatorV3 {
    uint8 public decimals;
    int256 public answer;
    uint256 public updatedAt;
    constructor(uint8 d) { decimals = d; }
    function set(int256 a, uint256 t) external { answer = a; updatedAt = t; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) { return (1, answer, 0, updatedAt, 1); }
}

contract ChainlinkRefOracleTest is Test {
    uint256 constant Q96 = 1 << 96;

    // r is the floor sqrt of x if r*r <= x < (r+1)^2
    function _isFloorSqrt(uint256 r, uint256 x) internal pure returns (bool) {
        if (r * r > x) return false;
        // (r+1)^2 can overflow for huge r, so compare the other way round
        return x - r * r <= 2 * r;
    }

    function test_ethUsd() public {
        // eth/usd, 8 decimals feed, token0 = weth (18), token1 = usdc (6). 2000 usd
        MockFeed f = new MockFeed(8);
        f.set(2000e8, 1234);
        ChainlinkRefOracle o = new ChainlinkRefOracle(f, 18, 6, false);
        (uint160 sqrtP, uint256 t) = o.latest();
        assertEq(t, 1234);
        // raw price = 2000e6 / 1e18 = 2e-9, so sqrtPrice ~ sqrt(2e-9) * 2^96
        uint256 priceX192 = FullMath.mulDiv(2000e8 * 1e6, 1 << 192, 1e8 * 1e18);
        assertTrue(_isFloorSqrt(sqrtP, priceX192));
        assertApproxEqRel(uint256(sqrtP), 3_543_200_000_000_000_000_000_000, 1e15); // sqrt(2e-9) * 2^96, within 0.1%
    }

    function test_invertedFeed() public {
        // feed quotes token0 per token1 (e.g. usd -> eth): answer 0.0005 with 8 decimals = 50000. token0 = usdc (6), token1 = weth (18)
        MockFeed f = new MockFeed(8);
        f.set(50000, 7);
        ChainlinkRefOracle o = new ChainlinkRefOracle(f, 6, 18, true);
        (uint160 sqrtP,) = o.latest();
        // raw token1/token0 = (1/0.0005) * 1e18 / 1e6 = 2000e12
        uint256 priceX192 = FullMath.mulDiv(1e18 * 1e8, 1 << 192, 50000 * 1e6);
        assertTrue(_isFloorSqrt(sqrtP, priceX192));
    }

    function test_equalDecimalsPriceOneIsQ96() public {
        MockFeed f = new MockFeed(8);
        f.set(1e8, 1);
        ChainlinkRefOracle o = new ChainlinkRefOracle(f, 18, 18, false);
        (uint160 sqrtP,) = o.latest();
        assertEq(uint256(sqrtP), Q96);
    }

    function test_nonPositiveAnswerGivesNoPrice() public {
        MockFeed f = new MockFeed(8);
        ChainlinkRefOracle o = new ChainlinkRefOracle(f, 18, 6, false);
        f.set(0, 99);
        (uint160 sqrtP, uint256 t) = o.latest();
        assertEq(sqrtP, 0);
        assertEq(t, 99);
        f.set(-5, 100);
        (sqrtP,) = o.latest();
        assertEq(sqrtP, 0);
    }

    function test_rejectsAbsurdDecimals() public {
        MockFeed f = new MockFeed(31);
        vm.expectRevert(bytes("decimals"));
        new ChainlinkRefOracle(f, 18, 6, false);
    }

    function testFuzz_resultIsAFloorSqrt(uint64 answer, uint8 dec0, uint8 dec1, uint8 fd, bool inv) public {
        dec0 = uint8(bound(dec0, 0, 24));
        dec1 = uint8(bound(dec1, 0, 24));
        fd = uint8(bound(fd, 0, 18));
        int256 a = int256(uint256(bound(answer, 1, type(uint64).max)));
        MockFeed f = new MockFeed(fd);
        f.set(a, 5);
        ChainlinkRefOracle o = new ChainlinkRefOracle(f, dec0, dec1, inv);
        uint256 num = inv ? 10 ** (uint256(dec1) + fd) : uint256(a) * 10 ** uint256(dec1);
        uint256 den = inv ? uint256(a) * 10 ** uint256(dec0) : 10 ** (uint256(dec0) + fd);
        // skip the combos where the price is so big the adapter is meant to revert
        try this.priceX192(num, den) returns (uint256 x) {
            (uint160 sqrtP,) = o.latest();
            if (sqrtP != 0) assertTrue(_isFloorSqrt(sqrtP, x));
            else assertTrue(x == 0 || _sqrtTooBig(x));
        } catch {
            vm.expectRevert();
            o.latest();
        }
    }

    function priceX192(uint256 num, uint256 den) external pure returns (uint256) { return FullMath.mulDiv(num, 1 << 192, den); }

    function _sqrtTooBig(uint256 x) internal pure returns (bool) {
        // sqrt(x) > uint160 max  <=>  x >= 2^320, which a uint256 can never be; so a 0 answer here only happens for x == 0
        return x == 0;
    }
}
