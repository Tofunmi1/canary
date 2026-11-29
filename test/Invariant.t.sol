// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import "../src/lib/Types.sol";
import {BatchStrategy} from "../src/periphery/BatchStrategy.sol";
import {Fixture} from "./Fixture.sol";
import {Mover} from "./Auto.t.sol";
import {TestVault} from "./helpers/TestVault.sol";
import {TestPair} from "./helpers/TestPair.sol";

// random walk over everything a user, a curator, a trader and a keeper can do. after every step the hook must
// really hold what its ledgers owe, each book's units must add up, and a full exit must always go through
contract Walk is Fixture {
    address[3] internal who = [address(0xA11CE), address(0xB0B), address(0xCA201)];
    mapping(bytes32 => uint256) public hits; // keyed by keccak of the action name // which actions actually went through

    TestVault vault; // lends token1. earns, loses and freezes as the walk goes
    TestPair pair; // holds both tokens, moves around the same way

    function vaults(uint256 seed, uint256 amt) external {
        if (address(vault) == address(0)) {
            vault = new TestVault(t1);
            c.allowReceipt(address(vault), true);
            // depositors need to be able to bring shares
            for (uint256 i; i < 3; ++i) {
                vm.startPrank(who[i]);
                t1.approve(address(vault), type(uint256).max);
                vault.deposit(1e24, who[i]);
                vault.approve(HOOK, type(uint256).max);
                vm.stopPrank();
            }
            t1.approve(address(vault), type(uint256).max);
            vault.deposit(1e24, address(this));
            vault.approve(HOOK, type(uint256).max);
            // and a two token receipt, same deal
            pair = new TestPair(t0, t1);
            c.allowReceipt(address(pair), true);
            c.setScoring(address(pair), true, false, 500); // this one is marked and scored, the vault isnt
            t0.approve(address(pair), type(uint256).max);
            t1.approve(address(pair), type(uint256).max);
            pair.join(1e24, 1e24, address(this));
            pair.approve(HOOK, type(uint256).max);
            for (uint256 i; i < 3; ++i) {
                pair.transfer(who[i], 2e23);
                vm.prank(who[i]);
                pair.approve(HOOK, type(uint256).max);
            }
        }
        uint256 what = seed % 7;
        if (what == 6) {
            // the pair gains on one side and loses on the other
            (uint256 h0, uint256 h1) = pair.held();
            int256 d0 = int256(h0 / (60 + (amt % 40)));
            int256 d1 = int256(h1 / (60 + ((amt >> 32) % 40)));
            pair.shift(amt % 2 == 0 ? d0 : -d0, (amt >> 8) % 2 == 0 ? d1 : -d1);
            pair.setPaused((amt >> 16) % 7 == 0);
            return;
        }
        if (what == 4) {
            if (amt % 2 == 0) vault.earn(vault.held() / (50 + (amt % 50)));
            else vault.lose(vault.held() / (50 + (amt % 50)));
            return;
        }
        if (what == 5) {
            vault.setPaused(amt % 3 == 0);
            vault.setFull(amt % 4 == 0);
            return;
        }
        for (uint8 b; b < 2; ++b) {
            address which = amt % 2 == 0 ? address(vault) : address(pair);
            uint256 left = c.parked(b, which);
            if (what == 3 && left != 0) {
                try c.redeemParked(b, which, bound(amt, 1, left)) {
                    hits[keccak256("redeemParked")]++;
                } catch {}
                return;
            }
        }
        uint32 id = _pick(seed >> 8);
        if (id == 0) return;
        if (what == 2) {
            // to redeem, go and find somebody who has something out. a random pick mostly doesnt
            uint32[] memory open_ = c.liveSleeves();
            for (uint256 i; i < open_.length; ++i) {
                if (c.getOutside(open_[i]).shares != 0) id = open_[i];
            }
        }
        Outside memory o = c.getOutside(id);
        if (what == 0) {
            uint256 idle1 = c.getSleeve(id).idle1;
            if (idle1 < 1e9) return;
            _syncOracle();
            try c.lend(id, address(vault), 0, bound(amt, 1e9, idle1), 0) {
                hits[keccak256("lend")]++;
            } catch {}
        } else if (what == 1) {
            Sleeve memory sl = c.getSleeve(id);
            if (sl.idle0 < 1e9 || sl.idle1 < 1e9) return;
            _syncOracle();
            try c.lend(id, address(pair), bound(amt, 1e9, sl.idle0), bound(amt >> 64, 1e9, sl.idle1), 0) {
                hits[keccak256("lendPair")]++;
            } catch {}
        } else if (o.shares != 0) {
            try c.redeemOutside(id, bound(amt, 1, o.shares)) {
                hits[keccak256("redeem")]++;
            } catch {}
        }
    }

    Mover mover; // some sleeves get switched to automatic runs with this

    function auto_(uint256 seed, uint256 shape) external {
        uint32 id = _pick(seed);
        if (id == 0) return;
        if (address(mover) == address(0)) {
            mover = new Mover(Ctx(c, manager, key.currency0, key.currency1));
            c.allowAuto(address(mover), true);
        }
        if (shape % 5 == 0) {
            c.setAuto(id, 0, 0);
        } else {
            c.setStrategy(id, address(mover));
            c.setAuto(id, int24(int256(1 + (shape % 20))), 60);
        }
    }

    function init() external {
        setUp();
        _boot();
        c.createBook();
        c.bootstrap(1, 100e18, 100e18, address(this));
        for (uint256 i; i < 3; ++i) _fundUser(who[i]);
    }

    function _pick(uint256 seed) internal view returns (uint32 id) {
        uint32[] memory ids = c.liveSleeves();
        return ids.length == 0 ? 0 : ids[seed % ids.length];
    }

    function deposit(uint256 a, uint256 b, uint256 amt) external {
        address u = who[a % 3];
        uint8 book = uint8(b % 2);
        uint256 units = c.getBook(book).units;
        if (units == 0) return;
        vm.prank(u);
        try c.deposit(book, bound(amt, 1e12, units / 2 + 1e12), type(uint128).max, type(uint128).max, u) {
            hits[keccak256("deposit")]++;
        } catch {}
    }

    function exit(uint256 a, uint256 b, uint256 amt) external {
        address u = who[a % 3];
        uint8 book = uint8(b % 2);
        uint256 mine = hook.unitsOf(book, u);
        if (mine == 0) return;
        vm.prank(u);
        c.exit(book, bound(amt, 1, mine), u); // must never fail
        hits[keccak256("exit")]++;
    }

    function open(uint256 b, uint256 v) external {
        uint8 book = uint8(b % 2);
        _syncOracle();
        uint256 nav = c.bookNav(book);
        if (nav < 1e18) return;
        try c.openSleeve(book, address(batch), bound(v, nav / 1000, nav / 101), MIN_BOND) {
            hits[keccak256("open")]++;
        } catch {}
    }

    function session(uint256 seed, uint256 shape) external {
        uint32 id = _pick(seed);
        if (id == 0) return;
        _syncOracle();
        Sleeve memory s = c.getSleeve(id);
        BatchStrategy.Op memory o;
        if (shape % 3 == 0 && s.ranges.length != 0) {
            Range memory r = s.ranges[seed % s.ranges.length];
            o = _op(r.lo, r.hi, -int256(bound(shape, 1, r.L)));
        } else if (shape % 3 == 1) {
            int24 w = int24(int256(60 * (1 + (shape % 20))));
            int24 centre = (_tick() / 60) * 60;
            uint256 L = _liqFor(centre - w, centre + w, s.idle0 / 2, s.idle1 / 2);
            if (L == 0) return;
            o = _op(centre - w, centre + w, int256(L));
        } else {
            bool z = shape % 2 == 0;
            uint256 have = z ? s.idle0 : s.idle1;
            if (have < 1e9) return;
            o = _swapOp(z, -int256(have / 10), z ? 4295128740 : 1461446703485210103287273052203988822378723970341);
        }
        try c.run(id, abi.encode(_one(o))) {
            hits[keccak256("session")]++;
        } catch {}
    }

    function trade(uint256 amt, bool z) external {
        // an hour on and the feed caught up, most of the time, so automatic runs get real chances
        if (amt % 3 != 0) {
            vm.warp(vm.getBlockTimestamp() + 2 minutes);
            vm.roll(vm.getBlockNumber() + 1 + (amt % 7)); // automatic runs take turns by block
            _syncOracle();
        }
        uint256 before = address(mover) == address(0) ? 0 : mover.runs();
        _swap(z, bound(amt, 1e15, 3e19));
        if (address(mover) != address(0) && mover.runs() > before) hits[keccak256("autoRan")]++;
        hits[keccak256("trade")]++;
    }

    function poke(uint256 dt) external {
        vm.warp(vm.getBlockTimestamp() + bound(dt, 6 minutes, 2 days));
        _syncOracle();
        c.poke(); // must never fail once due
        hits[keccak256("poke")]++;
    }

    function fundRelease(uint256 seed, uint256 amt, bool up) external {
        uint32 id = _pick(seed);
        if (id == 0) return;
        _syncOracle();
        if (up) {
            try c.fund(id, bound(amt, 1e12, 3e18)) {
                hits[keccak256("fund")]++;
            } catch {}
        } else {
            try c.release(id, uint16(bound(amt, 1, 9000))) {
                hits[keccak256("release")]++;
            } catch {}
        }
    }

    function stopOrClose(uint256 seed, bool shut) external {
        uint32 id = _pick(seed);
        if (id == 0) return;
        _syncOracle();
        if (shut) {
            c.close(id); // must never fail
            hits[keccak256("close")]++;
        } else {
            try c.stop(id) {
                hits[keccak256("stop")]++;
            } catch {}
        }
    }

    function vest(uint256 seed) external {
        uint32 n = hook.nextId();
        if (n == 0) return;
        c.releaseVested(uint32(1 + (seed % n)));
    }

    function check() external {
        _assertSolvent();
        for (uint8 b; b < 2; ++b) {
            uint256 sum = hook.unitsOf(b, address(this)) + c.getBook(b).escrow;
            for (uint256 i; i < 3; ++i) sum += hook.unitsOf(b, who[i]);
            assertEq(sum, c.getBook(b).units, "units dont add up");
        }
    }

    // from any state: close everything, everyone leaves, with the feed down
    function drain() external {
        oracle.setBroken(true);
        // the worst case: feed down AND everything outside frozen
        if (address(vault) != address(0)) {
            vault.setPaused(true);
            pair.setPaused(true);
        }
        uint32[] memory ids = c.liveSleeves();
        for (uint256 i; i < ids.length; ++i) {
            if (i % 2 == 0) c.close(ids[i]); // half of them stay open: exits must work around live sleeves
        }
        for (uint8 b; b < 2; ++b) {
            for (uint256 i; i < 3; ++i) {
                uint256 u = hook.unitsOf(b, who[i]);
                if (u == 0) continue;
                vm.prank(who[i]);
                c.exit(b, u, who[i]);
            }
            uint256 mine = hook.unitsOf(b, address(this));
            if (mine != 0) c.exit(b, mine, address(this));
        }
        _assertSolvent();
    }
}

contract InvariantTest is Test {
    Walk walk;

    function setUp() public {
        walk = new Walk();
        walk.init();
        bytes4[] memory sel = new bytes4[](11);
        sel[10] = Walk.vaults.selector;
        sel[0] = Walk.deposit.selector;
        sel[1] = Walk.exit.selector;
        sel[2] = Walk.open.selector;
        sel[3] = Walk.session.selector;
        sel[4] = Walk.trade.selector;
        sel[5] = Walk.poke.selector;
        sel[6] = Walk.fundRelease.selector;
        sel[7] = Walk.stopOrClose.selector;
        sel[8] = Walk.vest.selector;
        sel[9] = Walk.auto_.selector;
        targetContract(address(walk));
        targetSelector(FuzzSelector(address(walk), sel));
    }

    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 80
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_theLedgersAlwaysAddUp() public {
        walk.check();
    }

    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 80
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_everyoneCanAlwaysLeave() public {
        walk.drain();
    }
}

// guards against a walk that passes only because nothing in it works: a long seeded run, counting what went through
contract WalkCoverageTest is Test {
    function test_theWalkReallyDoesThings() public {
        Walk walk = new Walk();
        walk.init();
        for (uint256 i; i < 900; ++i) {
            uint256 r = uint256(keccak256(abi.encode("walk", i)));
            uint256 k = r % 11;
            uint256 a = r >> 16;
            uint256 b = r >> 80;
            uint256 d = r >> 160;
            if (k == 0) walk.deposit(a, b, d);
            else if (k == 1) walk.exit(a, b, d);
            else if (k == 2) walk.open(a, b);
            else if (k == 3) walk.session(a, b);
            else if (k == 4) walk.trade(a, b % 2 == 0);
            else if (k == 5) walk.poke(a);
            else if (k == 6) walk.fundRelease(a, b, d % 2 == 0);
            else if (k == 7) walk.stopOrClose(a, d % 4 == 0);
            else if (k == 8) walk.vest(a);
            else if (k == 9) walk.auto_(a, b);
            else walk.vaults(a, b);
            walk.check();
        }
        string[10] memory names = ["deposit", "exit", "open", "session", "trade", "poke", "fund", "release", "close", "autoRan"];
        for (uint256 i; i < 10; ++i) {
            uint256 n = walk.hits(keccak256(bytes(names[i])));
            console2.log(names[i], n);
            if (i == 9) assertGt(n, 10, "automatic runs stopped happening in the walk");
        }
        uint256 lends = walk.hits(keccak256("lend"));
        uint256 redeems = walk.hits(keccak256("redeem"));
        console2.log("lend", lends);
        console2.log("redeem", redeems);
        console2.log("lendPair", walk.hits(keccak256("lendPair")));
        assertGt(walk.hits(keccak256("lendPair")), 3, "two token lending stopped happening in the walk");
        assertGt(lends, 5, "lending stopped happening in the walk");
        assertGt(redeems, 3, "redeeming stopped happening in the walk");
        walk.drain();
    }
}
