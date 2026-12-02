// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";

import "../../src/lib/Types.sol";
import {ICanary} from "../../src/interfaces/ICanary.sol";
import {ICanaryStrategy} from "../../src/interfaces/ICanaryStrategy.sol";
import {Liq} from "../../src/lib/Liq.sol";
import {Fixture} from "../Fixture.sol";
import {TestVault} from "../helpers/TestVault.sol";

// RUN ME:   forge test --match-contract Examples -vv
// one of them: forge test --match-contract Examples --match-test test_1_ -vv
// see docs/RUN.md. a real v4 PoolManager and the real hook; the tokens, the price feed and the traders are made up

// -------------------------------------------------------------------------------------------------------------------
// A STRATEGY OF YOUR OWN. any contract with onSession. this one keeps its liquidity centred on the current price.
// change it, or write another next to it
// -------------------------------------------------------------------------------------------------------------------
contract Recenter is ICanaryStrategy {
    using StateLibrary for IPoolManager;

    ICanary immutable hook;
    IPoolManager immutable manager;
    PoolId immutable pool;

    constructor(ICanary h, IPoolManager m, PoolId id) {
        (hook, manager, pool) = (h, m, id);
    }

    // `caller` is whoever called hook.run. ANYONE can call it, so say who you listen to
    function onSession(uint32 id, address caller, bytes calldata data) external {
        require(msg.sender == address(hook), "only the hook");
        Sleeve memory s = hook.getSleeve(id);
        require(caller == s.curator, "only my curator");
        int24 half = abi.decode(data, (int24)); // half width in ticks, a multiple of 60

        // 1. take everything out
        for (uint256 i; i < s.ranges.length; ++i) {
            hook.lp(s.ranges[i].lo, s.ranges[i].hi, -int256(uint256(s.ranges[i].L)));
        }

        // 2. put it back around where the price is now. whatever doesnt fit stays idle
        (uint160 price, int24 tick,,) = manager.getSlot0(pool);
        int24 mid = (tick / 60) * 60;
        (int256 have0, int256 have1) = hook.inventory();
        uint256 L = Liq.forAmounts(
            price,
            TickMath.getSqrtPriceAtTick(mid - half),
            TickMath.getSqrtPriceAtTick(mid + half),
            uint256(have0),
            uint256(have1)
        );
        L = (L * 999) / 1000; // a little room for rounding
        hook.lp(mid - half, mid + half, int256(L));

        // 3. how much it may have in the pool shrinks when it loses, and depends on how narrow the range is. over the
        //    limit at the end = the whole run is refused. so place, ask, trim
        (uint256 inPool, uint256 cap) = hook.positionLimit();
        if (inPool > cap) hook.lp(mid - half, mid + half, -int256(L - (L * cap * 999) / (inPool * 1000)));
    }
}

contract Examples is Fixture {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    address curator = address(0xC0);
    address user = address(0xB0B);

    // =============================================================== 1. the whole life of a fund
    function test_1_fromFirstDepositToLastExit() public {
        _title("1. deposit, open a strategy, earn, collect the fee, leave");

        // someone starts the fund (book 0) with 500 of each token
        c.bootstrap(0, 500e18, 500e18, address(this));
        _fund("fund after the first deposit");

        // a second depositor buys in for 10%
        _fundUser(user); // test tokens + approval
        uint256 want = hook.unitsOf(0, address(this)) / 10;
        vm.prank(user);
        c.deposit(0, want, 100e18, 100e18, user);
        _fund("fund after the second");

        // a curator opens a sleeve: fund 0, a strategy contract, money worth 4.7, a bond
        uint32 id = _curatorOpens(address(batch), 4.7e18);
        _show("just opened", id);
        _poke(); // starts the clock. a new sleeve isnt scored for its first period

        // it takes a position on ticks -60..60 through BatchStrategy (you hand it a list of moves)
        _curatorDeploys(id, -60, 60);
        _poke();

        // traders trade back and forth, the sleeve collects fees
        _volume(6, 3e18);
        _scoreAndShow("after a good period", id);

        // its fee is paid in fund units, which unlock after 21 days
        vm.warp(vm.getBlockTimestamp() + 21 days);
        uint256 got = c.releaseVested(id);
        console2.log("curator fee, in fund units:", _n(got));
        assertGt(got, 0);

        // close, wait out the bond notice, take the bond back
        vm.prank(curator);
        c.close(id);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        vm.prank(curator);
        c.withdrawBond(id);

        // depositors leave. exit never needs a price
        uint256 before0 = t0.balanceOf(user);
        uint256 before1 = t1.balanceOf(user);
        uint256 mine = hook.unitsOf(0, user);
        vm.prank(user);
        c.exit(0, mine, user);
        console2.log("second depositor got back, token0:", _n(t0.balanceOf(user) - before0));
        console2.log("second depositor got back, token1:", _n(t1.balanceOf(user) - before1));
        c.exit(0, hook.unitsOf(0, address(this)), address(this));
        _fund("fund after both left (the curators units are still in it)");
        _assertSolvent();
    }

    // =============================================================== 2. wealth goes up and down
    function test_2_itGrowsWhenItEarnsAndShrinksWhenItDoesnt() public {
        _title("2. a good period, then a bad one");
        uint32 id = _ready(-60, 60);

        _volume(6, 3e18);
        _scoreAndShow("friendly volume: price ends where it began", id);
        assertGt(c.getSleeve(id).W, WAD);

        uint256 peak = c.getSleeve(id).W;
        _moveBy(300); // price +3%, the narrow range is left behind
        _scoreAndShow("price jumped 3%", id);
        assertLt(c.getSleeve(id).W, peak);
    }

    // =============================================================== 3. the longer limit
    function test_3_beatingThePoolIsNotEnough() public {
        _title("3. it sells all its token0, then token0 gets dearer");
        c.bootstrap(0, 500e18, 500e18, address(this));
        uint32 id = _curatorOpens(address(batch), 4e18);
        _poke();

        uint256 all = c.getSleeve(id).idle0;
        vm.prank(curator);
        c.run(id, abi.encode(_one(_swapOp(true, -int256(all), TickMath.MIN_SQRT_PRICE + 1))));

        _moveBy(400);
        int256 x = _scoreAndShow("price +4%", id);
        // price moves taken out it did about nothing, so no gain. but full range kept half its token0 and it didnt:
        // it is now about 2% behind, far past the 2% a YEAR it is allowed, and gains wont count until thats made up
        assertLe(x, 0);
        int256 behind = c.getSleeve(id).lagSum;
        console2.log("behind full range, in bps:", uint256(-behind) / 1e14);
        assertApproxEqAbs(behind, -0.02e18, 0.003e18);
    }

    // =============================================================== 4. your own strategy
    function test_4_yourOwnStrategy() public {
        _title("4. Recenter (the contract at the top of this file)");
        c.bootstrap(0, 500e18, 500e18, address(this));
        Recenter mine = new Recenter(c, manager, key.toId());
        uint32 id = _curatorOpens(address(mine), 4.7e18);
        _poke();

        vm.prank(curator);
        c.run(id, abi.encode(int24(120))); // whatever bytes your strategy wants
        _poke();

        // a made up market: drift up, recentre each time, with some volume. CHANGE THIS and see what happens
        for (uint256 i; i < 4; ++i) {
            _volume(4, 3e18);
            _moveBy(40);
            _syncOracle();
            vm.prank(curator);
            c.run(id, abi.encode(int24(120)));
            _volume(4, 3e18);
            _scoreAndShow(string.concat("period ", vm.toString(i + 1)), id);
        }
        _assertSolvent();
    }

    // =============================================================== 5. what it refuses
    function test_5_limits() public {
        _title("5. things that must fail");
        uint32 id = _ready(-60, 60);

        vm.prank(user);
        vm.expectRevert(); // the strategy only listens to its curator
        c.run(id, abi.encode(_one(_op(-60, 60, 1000))));
        console2.log("a stranger cant drive the strategy");

        vm.prank(user);
        vm.expectRevert();
        c.fund(id, 1e17);
        console2.log("a stranger cant give it money");

        vm.prank(curator);
        vm.expectRevert(); // OverCap: wealth decides how much it may hold
        c.fund(id, 200e18);
        console2.log("it cant hold more than its wealth allows");

        vm.expectRevert(); // NotDue: _ready scored a moment ago
        c.poke();
        console2.log("scoring cant be spammed");
    }

    // =============================================================== 6. lending outside the pool
    function test_6_lendToAVault() public {
        _title("6. lend to an ERC-4626 vault (a test one)");
        TestVault vault = new TestVault(t1);
        c.allowReceipt(address(vault), true); // admin decides which vaults exist
        uint32 id = _ready(-60, 60);
        int256 halfOfIt = int256(uint256(c.getSleeve(id).ranges[0].L / 2));
        vm.prank(curator);
        c.run(id, abi.encode(_one(_op(-60, 60, -halfOfIt)))); // take half out of the pool so there is something to lend

        uint256 amount = c.getSleeve(id).idle1 / 2;
        uint256 fundBefore = c.bookNav(0);
        vm.prank(curator);
        c.lend(id, address(vault), 0, amount, 0);
        _show("lent", id);
        console2.log("  out in the vault (token1):", _n(c.getOutside(id).cost1));

        vault.earn(amount / 100); // the vault makes 1%
        uint256 shares = c.getOutside(id).shares;
        vm.prank(curator);
        c.redeemOutside(id, shares);
        _show("brought back", id);
        // by default the interest is the FUNDS, not the strategys score. admin can switch scoring on per vault
        // (setScoring), see test/Scored.t.sol
        console2.log("  the vault paid (token1):      ", _n(amount / 100));
        console2.log("  fund is up by (token1):       ", _n(c.bookNav(0) - fundBefore));
        _assertSolvent();
    }

    // ---------------------------------------------------------------- helpers

    function _curatorOpens(address strategy, uint256 value) internal returns (uint32 id) {
        _fundUser(curator);
        vm.prank(curator);
        id = c.openSleeve(0, strategy, value, MIN_BOND);
    }

    function _curatorDeploys(uint32 id, int24 lo, int24 hi) internal {
        Sleeve memory s = c.getSleeve(id);
        uint256 L = _liqFor(lo, hi, s.idle0, s.idle1);
        vm.prank(curator);
        c.run(id, abi.encode(_one(_op(lo, hi, int256(L)))));
    }

    // fund + a curators sleeve with a position, past its first period
    function _ready(int24 lo, int24 hi) internal returns (uint32 id) {
        c.bootstrap(0, 500e18, 500e18, address(this));
        id = _curatorOpens(address(batch), 4.7e18);
        _poke();
        _curatorDeploys(id, lo, hi);
        _poke();
    }

    // move the PRICE by `bps`
    function _moveBy(int256 bps) internal {
        (uint160 p,,,) = manager.getSlot0(key.toId());
        // sqrt price moves about half as much as the price
        uint160 target = uint160(uint256(int256(uint256(p)) + (int256(uint256(p)) * bps) / 20_000));
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(bps < 0, -int256(1e24), target),
            PoolSwapTest.TestSettings(false, false),
            ""
        );
    }

    function _scoreAndShow(string memory what, uint32 id) internal returns (int256 x) {
        vm.recordLogs();
        _poke();
        x = _lastExcess(id);
        _show(what, id);
        console2.log(string.concat("  score this period: ", _pct(x)));
    }

    function _title(string memory t) internal pure {
        console2.log("");
        console2.log(t);
    }

    function _show(string memory what, uint32 id) internal view {
        Sleeve memory s = c.getSleeve(id);
        console2.log(string.concat("> ", what));
        console2.log("  sleeve value (token1):", _n(c.sleeveValue(id)));
        console2.log("  wealth W (starts 1):  ", _n(s.W));
        console2.log(string.concat("  fee record:            ", _signed(s.cumG)));
    }

    function _fund(string memory what) internal view {
        console2.log(string.concat("> ", what, ": ", _n(c.bookNav(0))));
    }

    // 18 decimals -> "12.3456"
    function _n(uint256 v) internal pure returns (string memory) {
        string memory frac = vm.toString((v % 1e18) / 1e14);
        while (bytes(frac).length < 4) frac = string.concat("0", frac);
        return string.concat(vm.toString(v / 1e18), ".", frac);
    }

    function _signed(int256 v) internal pure returns (string memory) {
        return string.concat(v < 0 ? "-" : "+", _n(uint256(v < 0 ? -v : v)));
    }

    function _pct(int256 x) internal pure returns (string memory) {
        return string.concat(_signed(x * 100), "%");
    }
}
