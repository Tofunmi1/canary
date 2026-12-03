// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {CanaryBase} from "../../src/CanaryBase.sol";
import "../../src/lib/Types.sol";
import {Fixture} from "../Fixture.sol";

// the tail check in PREREG.md. a score cant see a risk that hasnt happened yet, so what matters is how much a strategy
// that LOOKS good could lose the day it does. here: a record worth 10x its start, everything the crash limit allows in
// a narrow range, then a 20% jump. compared with the same fund without that strategy
contract TailLossTest is Fixture {
    uint256 constant MOST = 6; // 0.06% of the fund, in hundredths of a percent

    function _cfg() internal pure override returns (Config memory c) {
        c = super._cfg();
        c.w0 = 1e17; // 10% of the fund: what a record of 10x would allow in the 1% setup
    }

    function _perUnit() internal view returns (uint256) {
        return (c.bookNav(0) * 1e18) / c.getBook(0).units;
    }

    // the market jumps and the feed follows
    function _jump(int24 ticks) internal {
        int24 to = _tick() + ticks;
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(ticks < 0, -1e27, TickMath.getSqrtPriceAtTick(to)),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
        _syncOracle();
    }

    // as much as the contract lets into +-1.2%
    function _fillToTheLimit(uint32 id) internal returns (uint256 inPool) {
        Sleeve memory s = c.getSleeve(id);
        uint256 L = _liqFor(-120, 120, s.idle0, s.idle1);
        try c.run(id, abi.encode(_one(_op(-120, 120, int256(L))))) {}
        catch (bytes memory why) {
            require(bytes4(why) == CanaryBase.OverCap.selector, "other refusal");
            uint256 tried;
            uint256 allowed;
            assembly {
                tried := mload(add(why, 36))
                allowed := mload(add(why, 68))
            }
            L = (L * allowed * 998) / (tried * 1000);
            c.run(id, abi.encode(_one(_op(-120, 120, int256(L)))));
        }
        Range memory r = c.getSleeve(id).ranges[0];
        assertGt(r.L, 0);
        inPool = c.sleeveValue(id) - 0; // the whole sleeve, for the log
    }

    function _check(int24 ticks, string memory label) internal {
        _boot();
        uint256 clean = vm.snapshotState();
        _jump(ticks);
        uint256 without = _perUnit();
        vm.revertToState(clean);

        uint32 id = c.openSleeve(0, address(batch), (c.bookNav(0) * 99) / 1000, MIN_BOND);
        uint256 nav = c.bookNav(0);
        uint256 holds = _fillToTheLimit(id);
        uint128 L = c.getSleeve(id).ranges[0].L;
        _jump(ticks);
        uint256 with_ = _perUnit();

        // in millionths of the fund. negative = the fund did BETTER with the strategy there
        int256 extra = (int256(without) - int256(with_)) * 1e6 / int256(without);
        console2.log(label);
        console2.log("  strategy holds, hundredths of a percent of the fund", (holds * 10_000) / nav);
        console2.log("  range liquidity", L);
        console2.log("  extra loss to the fund, millionths", extra);
        assertLe(extra, int256(MOST * 100));
    }

    function test_aTwentyPercentJumpUp() public {
        _check(1823, "price +20%");
    }

    function test_aTwentyPercentDrop() public {
        _check(-2231, "price -20%");
    }
}
