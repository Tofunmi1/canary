// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import "../src/lib/Types.sol";
import {Fixture} from "./Fixture.sol";

// the score: x = min(h - reserve, max(h, 0)). a gain only counts as far as it BOTH beat the reserve (price direction
// out) AND made money. behind the reserve counts in full. tested against a market where the reserve itself loses
contract ReserveScoreTest is Fixture {
    function _cfg() internal pure override returns (Config memory c) {
        c = super._cfg();
        c.leak = 5e17;
    }

    // the price jumps, the feed follows, hardly anyone else trades: whoever provides liquidity loses to this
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

    function _started(int24 lo, int24 hi) internal returns (uint32 id) {
        id = _open();
        _deploy(id, lo, hi);
        _poke(); // the record starts with this on
    }

    function _scoreOf(uint32 id) internal returns (int256) {
        _poke();
        return _lastExcess(id);
    }

    function test_aCopyOfTheReserveKeepsItsRecordWhenTheReserveLoses() public {
        uint32 id = _started(-887220, 887220);
        vm.recordLogs();
        _jump(600);
        int256 x = _scoreOf(id);
        assertApproxEqAbs(x, 0, 2e13, "a copy beats nothing and loses to nothing"); // within 0.002%
        assertGt(c.getSleeve(id).W, (WAD * 99) / 100);
    }

    function test_moneyParkedWhereItNeverTradesCannotGain() public {
        uint32 id = _started(6000, 6600); // far above the price
        vm.recordLogs();
        _jump(600);
        _jump(-600);
        int256 x = _scoreOf(id);
        assertLe(x, 1e9, "beating a losing reserve by doing nothing earns nothing");
        assertLe(c.getSleeve(id).W, WAD);
    }

    // the gap this change would open on its own: reserve loses, the manager loses LESS by trading back and forth
    function test_losingByTradingStillCountsWhenTheReserveLosesMore() public {
        uint32 id = _open();
        _poke();
        vm.recordLogs();
        _jump(1500); // a big move: the reserve loses far more than a few swap fees
        _jump(-1500);
        Sleeve memory s = c.getSleeve(id);
        c.run(id, abi.encode(_one(_swapOp(false, -int256(s.idle1 / 4), TickMath.MAX_SQRT_PRICE - 1))));
        _poke();
        int256 x = _lastExcess(id);
        console2.log("score");
        console2.log(x);
        console2.log("record", c.getSleeve(id).W);
        assertLt(c.getSleeve(id).W, (WAD * 999) / 1000, "money given away still lowers the record");
    }

    function test_makingMoneyAndBeatingTheReserveGrows() public {
        uint32 id = _started(-600, 600);
        vm.recordLogs();
        _volume(8, 3e18); // friendly trading: a narrow range earns more than the reserve
        int256 x = _scoreOf(id);
        assertGt(x, 0);
        assertGt(c.getSleeve(id).W, WAD);
    }
}
