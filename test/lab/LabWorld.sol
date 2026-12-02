// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolDonateTest} from "v4-core/test/PoolDonateTest.sol";

import {LabTok, LabFeed} from "./base/LabTok.sol";
import {LabMath} from "./base/LabMath.sol";
import {LabStrategy, Env} from "./base/LabStrategy.sol";
import {LabHook} from "./base/LabHook.sol";
import {LabRouter} from "./base/LabRouter.sol";
import {ReplayRouter} from "./base/ReplayRouter.sol";
import {Day, DayReader} from "./base/LabDay.sol";
import {LabLend} from "./venues/LabLend.sol";
import {LabPerp} from "./venues/LabPerp.sol";
import {LabVol} from "./venues/LabVol.sol";

// ONE REAL DAY with a strategy in it. every recorded trade and every recorded liquidity change happens again in a v4
// pool that starts exactly where the real one did. there is nothing to tune: the only choices are the strategy and
// how much money it has. what is assumed:
//   * traders send the same amounts they really sent. they go elsewhere if the strategy's swap callbacks would give
//     them less (after the extra gas)
//   * if the strategy's liquidity or trades push the pool away from the real price, arbitrage brings it back
//   * its own transactions pay that day's real gas price plus a tip, and get attacked whenever attacking pays
abstract contract LabWorld is Test {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    // beforeSwap | afterSwap | beforeSwapReturnDelta
    address internal constant HOOK_AT = address(0x1ab00000000000000000000000000000000000c8);
    uint160 internal constant SQRT_1 = 79228162514264337593543950336;

    uint256 internal constant BAR_BLOCKS = 75; // the strategy gets a turn every 15 minutes
    uint256 internal constant SAMPLE_BARS = 8; // value measured every 2 hours
    uint256 internal constant TIP_WEI = 1 gwei;
    // the real pool charges the trader 0.05%, of which the protocol keeps 1/n (that days setting). v4 has the same two
    // parts, so each day sets them to add back up to 0.05%
    uint256 internal constant FEE_PIPS = 500;

    struct Result {
        uint256 start; // all values in USDC units at the true price
        uint256 end; // what the strategy really gets back after unwinding. gas NOT yet taken off
        uint256 hold; // doing nothing with the starting tokens
        uint256 gasCost; // what its transactions cost
        uint256 fees; // fees collected through the toolkit
        uint256 worstFall; // WAD, largest drop of value from a high
        int256 exposure; // WAD. 1 = moves like holding only ETH, 0 = doesnt care
        uint256 txs;
        uint256 attacked;
        uint256 attackerGot;
        uint256 lpOps;
        uint256 swaps;
        uint256 fills;
        uint256 barGasMax;
        uint256 trades; // real trades replayed
        uint256 turnedAway;
        uint256 gasLost; // of those, lost only because of the extra gas
        uint256 pickedOff;
        uint256 drift; // WAD, furthest the lab pool got from the real price at the end of a bar
        uint256 errors;
        uint256 hookErrors;
        uint256 liquidations;
        uint256 unwindFailed;
        uint256 standIns; // actions on venues that have never been compared with a real one
        bytes firstError;
    }

    struct Run {
        uint256 i; // next event
        uint256 oracle; // next oracle update
        uint256 bars;
        uint256 peak;
        uint256 last;
        uint256 lastPrice;
        int256 xy;
        int256 xx;
        uint256 probedAt; // truth when informed traders last poked the strategy
    }

    IPoolManager internal manager;
    LabTok internal t0;
    LabTok internal t1;
    LabFeed internal feed;
    LabHook internal hook;
    LabRouter internal router;
    ReplayRouter internal replayer;
    PoolDonateTest internal donor;
    LabLend internal lend;
    LabPerp internal perp;
    LabVol internal vol;
    PoolKey internal key;
    LabStrategy internal strat;

    uint256 internal capital0;
    uint256 internal capital1;
    uint256 internal gasPriceWei;
    uint256 private protocolDiv;
    bool internal attacks = true; // only tests turn this off
    uint256 private picked;
    uint256 private lastBarGas;
    bool private lastActed;

    function _loadDay(string memory name) internal view returns (Day memory) {
        return DayReader.load(string.concat("test/lab/data/", name, ".lab.json"));
    }

    function _build(Day memory d) internal {
        picked = 0;
        vm.warp(d.timestamp);
        manager = IPoolManager(deployCode("out/PoolManager.sol/PoolManager.json", abi.encode(address(this))));
        t0 = new LabTok();
        t1 = new LabTok();
        if (address(t0) > address(t1)) (t0, t1) = (t1, t0);
        feed = new LabFeed();
        feed.set(d.startPrice);
        deployCodeTo("LabHook.sol:LabHook", abi.encode(manager, address(this)), HOOK_AT);
        hook = LabHook(HOOK_AT);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 0x800000, 10, IHooks(HOOK_AT));
        manager.initialize(key, d.startPrice);
        // protocol part p, lp part l, with p + l - p*l/1e6 = 500
        uint24 theirs = d.protocolDiv == 0 ? 0 : uint24(FEE_PIPS / d.protocolDiv);
        uint24 lps = uint24(((FEE_PIPS - theirs) * 1e6 + (1e6 - theirs) / 2) / (1e6 - theirs));
        hook.setBaseFee(key, lps);
        manager.setProtocolFeeController(address(this));
        manager.setProtocolFee(key, theirs | (theirs << 12));
        protocolDiv = d.protocolDiv;
        router = new LabRouter(manager, feed);
        replayer = new ReplayRouter(manager);
        donor = new PoolDonateTest(manager);
        lend = new LabLend(feed, t0, t1);
        perp = new LabPerp(feed, t0, t1);
        vol = new LabVol(feed, t0, t1, manager);
        vol.setKey(key);
        feed.allow(address(router));
        feed.allow(address(lend));
        feed.allow(address(perp));
        feed.allow(address(vol));
        // lending follows Aave as it was that day
        lend.setRates([d.aave0[0], d.aave1[0]], [d.aave0[1], d.aave1[1]], 10_000);
        lend.setRisk([d.aave0[2], d.aave1[2]], [d.aave0[3], d.aave1[3]], d.aave0[4] > d.aave1[4] ? d.aave0[4] : d.aave1[4]);

        address[6] memory pots = [address(router), address(replayer), address(lend), address(perp), address(vol), address(this)];
        for (uint256 i; i < 6; ++i) {
            t0.mint(pots[i], 1e40);
            t1.mint(pots[i], 1e40);
        }
        t0.approve(address(donor), type(uint256).max);
        t1.approve(address(donor), type(uint256).max);
        for (uint256 i; i < d.seedL.length; ++i) {
            replayer.modify(key, int24(d.seedLo[i]), int24(d.seedHi[i]), int256(d.seedL[i]), bytes32(uint256(i < d.ownSeeds ? 0 : 1)));
        }
        gasPriceWei = d.baseFeeWei[0] + TIP_WEI;
    }

    // `usd` dollars, half in each token at the day's opening price
    function _plug(LabStrategy s, uint256 usd) internal {
        strat = s;
        capital1 = (usd * 1e6) / 2;
        capital0 = _to0(capital1, feed.sqrtP());
        lend.open(address(s));
        perp.open(address(s));
        vol.open(address(s));
        t0.mint(address(s), capital0);
        t1.mint(address(s), capital1);
        s.init(Env(manager, key, t0, t1, feed, lend, perp, vol, HOOK_AT));
        hook.plug(s);
    }

    function _to0(uint256 v1, uint160 p) internal pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(v1, 1 << 96, p), 1 << 96, p);
    }

    function _gasValue(uint256 gasUsed) internal view returns (uint256) {
        return LabMath.in1(gasUsed * gasPriceWei, 0, feed.truth());
    }

    // everything the strategy owns, in dollars at the true price. venue debt counts against it
    function _equity() internal view returns (uint256) {
        uint256 a0 = t0.balanceOf(address(strat)) + manager.balanceOf(address(strat), uint160(address(t0)));
        uint256 a1 = t1.balanceOf(address(strat)) + manager.balanceOf(address(strat), uint160(address(t1)));
        int256 v = int256(LabMath.in1(a0, a1, feed.truth())) + lend.equity() + perp.equity() + vol.equity();
        return v > 0 ? uint256(v) : 0;
    }

    function _actions() internal view returns (uint256) {
        return strat.lpOps() + hook.strategySwaps() + lend.actions() + perp.actions() + vol.actions();
    }

    // ================================================================ the day
    function _play(Day memory d, uint256 stopAfterEvents) internal returns (Result memory r) {
        r.start = LabMath.in1(capital0, capital1, feed.truth());
        Run memory k;
        k.peak = r.start;
        k.last = r.start;
        k.lastPrice = feed.truth();
        _start(r);
        uint256 n = stopAfterEvents == 0 || stopAfterEvents > d.kind.length ? d.kind.length : stopAfterEvents;
        uint256 nextBar = d.first + BAR_BLOCKS;
        while (k.i < n) {
            uint256 b = d.blockNo[k.i];
            while (nextBar <= b) {
                _barAt(d, k, r, nextBar);
                nextBar += BAR_BLOCKS;
            }
            _oracleTo(d, k, b);
            while (k.i < n && d.blockNo[k.i] == b) {
                _event(d, k.i, r);
                ++k.i;
            }
            _arbitrage();
            if (hook.forward()) _pickOff(k);
        }
        if (stopAfterEvents == 0) {
            while (nextBar <= d.last + 1) {
                _barAt(d, k, r, nextBar);
                nextBar += BAR_BLOCKS;
            }
        }
        _sample(r, k, true);
        r.hold = LabMath.in1(capital0, capital1, feed.truth());
        r.exposure = k.xx == 0 ? int256(0) : (k.xy * 1e18) / k.xx;
        r.swaps = hook.strategySwaps();
        r.fills = hook.fills();
        r.hookErrors = hook.hookErrors();
        r.pickedOff = picked;
        r.liquidations = lend.liquidations() + perp.liquidations() + vol.liquidations();
        r.standIns = perp.actions() + vol.actions();
    }

    function _start(Result memory r) private {
        uint256 g = gasleft();
        try strat.start() {}
        catch (bytes memory why) {
            ++r.errors;
            r.firstError = why;
        }
        g -= gasleft();
        if (_actions() != 0) {
            r.gasCost += _gasValue(g + 21_000);
            ++r.txs;
        }
    }

    function _oracleTo(Day memory d, Run memory k, uint256 b) private {
        while (k.oracle < d.oracleBlock.length && d.oracleBlock[k.oracle] <= b) {
            feed.publish(uint160(d.oraclePrice[k.oracle]));
            ++k.oracle;
        }
    }

    function _barAt(Day memory d, Run memory k, Result memory r, uint256 b) private {
        vm.warp(d.timestamp + (b - d.first) * 12);
        _oracleTo(d, k, b - 1);
        uint256 g = ((b - d.first) * d.baseFeeWei.length) / (d.last - d.first + 1);
        gasPriceWei = d.baseFeeWei[g < d.baseFeeWei.length ? g : d.baseFeeWei.length - 1] + TIP_WEI;
        lend.step(BAR_BLOCKS * 12);
        perp.step(BAR_BLOCKS * 12);
        vol.step();

        if (attacks) _attack(r);
        else _bar(r);
        if (lastBarGas > r.barGasMax) r.barGasMax = lastBarGas;
        if (lastActed) {
            r.gasCost += _gasValue(lastBarGas + 21_000);
            ++r.txs;
        }
        (uint160 p,,,) = manager.getSlot0(key.toId());
        uint256 f = feed.truth();
        uint256 off = ((p > f ? p - f : f - p) * 1e18) / f;
        if (off > r.drift) r.drift = off;
        if (++k.bars % SAMPLE_BARS == 0) _sample(r, k, false);
    }

    function _event(Day memory d, uint256 i, Result memory r) private {
        if (d.kind[i] == 1) {
            replayer.modify(key, int24(d.lo[i]), int24(d.hi[i]), d.dL[i], 0);
        } else if (d.kind[i] == 2) {
            // a flash loan fee, less the protocols part, reaches whoever is providing right now
            uint256 n_ = protocolDiv;
            donor.donate(key, d.paid0[i] - (n_ == 0 ? 0 : d.paid0[i] / n_), d.paid1[i] - (n_ == 0 ? 0 : d.paid1[i] / n_), "");
        } else if (d.amountIn[i] != 0) {
            _trader(d.zeroForOne[i] == 1, d.amountIn[i], r);
            feed.setTruth(uint160(d.price[i])); // where the real market stood after this trade
        }
    }

    function _trader(bool zeroForOne, uint256 amount, Result memory r) internal {
        ++r.trades;
        uint256 minOut;
        if (hook.forward()) {
            bool ok;
            (ok, minOut) = _worthIt(zeroForOne, amount, r);
            if (!ok) {
                ++r.turnedAway;
                return;
            }
        }
        try router.retail(key, zeroForOne, amount, minOut) {}
        catch {
            ++r.turnedAway;
        }
    }

    // the trader compares with the same pool minus the strategy's callbacks, and pays for the gas the callbacks burn
    function _worthIt(bool z, uint256 amount, Result memory r) private returns (bool, uint256 minOut) {
        hook.setMute(true);
        uint256 g = gasleft();
        minOut = router.quote(key, z, amount);
        uint256 plain = g - gasleft();
        hook.setMute(false);
        g = gasleft();
        uint256 out = router.quote(key, z, amount);
        uint256 live = g - gasleft();
        if (out < minOut) return (false, minOut);
        if (live <= plain) return (true, minOut);
        uint256 cost = _gasValue(live - plain);
        if (!z) cost = _to0(cost, feed.truth());
        if (out >= minOut + cost) return (true, minOut);
        ++r.gasLost;
        return (false, minOut);
    }

    function _arbitrage() internal {
        for (uint256 it; it < 3; ++it) {
            uint256 f = feed.truth();
            (uint160 cur,,,) = manager.getSlot0(key.toId());
            bool z = cur > f;
            uint256 gap = ((z ? cur - f : f - cur) * 2e6) / f; // price gap in pips, near enough
            if (gap <= FEE_PIPS) return;
            bool done;
            // aim where the fee still leaves profit. a strategy may have changed what arbitrage costs, so back off
            for (uint256 i; i < 3 && !done; ++i) {
                uint256 off = FEE_PIPS / 2 + i * FEE_PIPS;
                uint160 target = uint160((f * (z ? 2e6 + off : 2e6 - off)) / 2e6);
                if (z ? target >= cur : target <= cur) break;
                try router.arbitrage(key, z, 1e30, target) {
                    done = true;
                } catch {}
            }
            if (!done) return;
        }
    }

    // informed traders also poke at whatever a strategy does DURING swaps with smaller orders, and keep any that pay
    // at the true price. looked at again whenever the price has moved 0.05%
    function _pickOff(Run memory k) internal {
        uint256 f = feed.truth();
        if (k.probedAt != 0 && ((f > k.probedAt ? f - k.probedAt : k.probedAt - f) * 4000) < f) return;
        k.probedAt = f;
        for (uint256 side; side < 2; ++side) {
            bool z = side == 0;
            uint160 lim = z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
            uint256 base = z ? capital0 : capital1;
            uint256[3] memory sizes = [base / 2, base / 10, base / 50];
            for (uint256 i; i < 3; ++i) {
                for (uint256 n; n < 3; ++n) {
                    try router.arbitrage(key, z, sizes[i], lim) {
                        ++picked;
                    } catch {
                        break;
                    }
                }
            }
        }
    }

    // ================================================================ the strategy's turn
    function _bar(Result memory r) private {
        uint256 before = _actions();
        uint256 g = gasleft();
        try strat.bar() {}
        catch (bytes memory why) {
            ++r.errors;
            if (r.firstError.length == 0) r.firstError = why;
        }
        lastBarGas = g - gasleft();
        lastActed = _actions() != before;
    }

    // the attacker sees the strategy's transaction before it lands. they try trading ahead of it, either way, at a
    // few sizes up to 64x the strategy's money, and unwinding right after. they only do it if it pays after gas
    function _attack(Result memory r) private {
        uint256 snap = vm.snapshotState();
        uint256 before = _actions();
        bool wants;
        try strat.bar() {
            wants = _actions() != before;
        } catch {}
        vm.revertToStateAndDelete(snap);
        if (!wants) {
            _bar(r);
            return;
        }
        uint256 bestGain;
        uint256 bestSize;
        bool bestDir;
        for (uint256 side; side < 2; ++side) {
            uint256 size = (side == 0 ? capital0 : capital1) / 4;
            for (uint256 i; i < 5; ++i) {
                snap = vm.snapshotState();
                uint256 gain = _sandwich(side == 0, size);
                vm.revertToStateAndDelete(snap);
                if (gain > bestGain) (bestGain, bestSize, bestDir) = (gain, size, side == 0);
                size *= 4;
            }
        }
        if (bestGain == 0) {
            _bar(r);
            return;
        }
        ++r.attacked;
        uint256 got = router.retail(key, bestDir, bestSize, 0);
        _bar(r);
        router.retail(key, !bestDir, got, 0);
        r.attackerGot += bestGain;
    }

    // profit of front run + strategy + back run, 0 if it doesnt pay or the strategy's transaction would fail
    function _sandwich(bool z, uint256 size) private returns (uint256) {
        uint256 got = router.retail(key, z, size, 0);
        try strat.bar() {}
        catch {
            return 0;
        }
        uint256 back = router.retail(key, !z, got, 0);
        uint160 f = feed.truth();
        uint256 paid = LabMath.in1(z ? size : 0, z ? 0 : size, f);
        uint256 received = LabMath.in1(z ? back : 0, z ? 0 : back, f);
        uint256 cost = _gasValue(250_000);
        return received > paid + cost ? received - paid - cost : 0;
    }

    // ================================================================ measuring
    // make it give everything back, count, roll that back
    function _sample(Result memory r, Run memory k, bool last) private {
        uint256 snap = vm.snapshotState();
        bool failed;
        uint256 before = _actions();
        uint256 g = gasleft();
        try strat.unwind() {}
        catch (bytes memory why) {
            failed = true;
            if (r.firstError.length == 0) r.firstError = why;
        }
        g -= gasleft();
        uint256 closing = _actions() != before ? _gasValue(g + 21_000) : 0;
        uint256 v = _equity();
        uint256 fees = LabMath.in1(strat.fees0(), strat.fees1(), feed.truth());
        uint256 ops = strat.lpOps();
        vm.revertToStateAndDelete(snap);
        if (last) {
            r.end = v;
            r.fees = fees;
            r.lpOps = ops;
            r.gasCost += closing;
        }
        if (failed) {
            // what it holds in the pool cant be counted if it cant get it out. dont chart a number that means nothing
            ++r.unwindFailed;
            return;
        }
        if (v > k.peak) k.peak = v;
        uint256 fall = ((k.peak - v) * 1e18) / k.peak;
        if (fall > r.worstFall) r.worstFall = fall;
        // slope of value changes against price changes
        uint256 f = feed.truth();
        int256 p = int256(FullMath.mulDiv(f, f, 1 << 96));
        int256 q = int256(FullMath.mulDiv(k.lastPrice, k.lastPrice, 1 << 96));
        int256 x = ((p - q) * 1e9) / q;
        int256 y = ((int256(v) - int256(k.last)) * 1e9) / int256(r.start);
        k.xy += x * y;
        k.xx += x * x;
        k.last = v;
        k.lastPrice = f;
    }
}
