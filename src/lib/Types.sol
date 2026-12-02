// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

uint256 constant MAX_LIVE = 5; // sleeves open at once, across all books
uint256 constant MAX_RANGES = 6; // per sleeve
uint8 constant MAX_BOOKS = 4;
uint256 constant MAX_RELEASE = 64; // vested fee entries one claim goes through
uint256 constant QUOTE_GAS = 1_200_000; // for one trial redemption
uint256 constant MAX_RECEIPTS = 8; // outside receipts that can ever be approved (deposit and exit walk this list)
uint256 constant OUTSIDE_SHARE = 0.2e18; // most of a book that may be out in vaults, counted at cost

// how a receipt's money is scored. off (the default) = counted at cost, and wealth cant rise while its out
struct Scoring {
    bool on;
    bool reports; // it reports its own token0 exposure (IExposure)
    uint16 hurdleBps; // yearly return it has to beat
}

// money a sleeve has outside the pool. size limits always use what went in. the SCORE uses `mark`, and only for
// receipts with scoring on
struct Outside {
    address vault; // the sleeve holds this receipt's shares. one at a time
    uint256 shares;
    uint256 cost0; // tokens put in, for the shares still held
    uint256 cost1;
    uint256 mark; // token1 value from the last trial redemption. 0 when not scored
    int256 exp0; // token0 amount it moves with, from the same moment
    uint40 markedAt; // last trial that WORKED
    uint40 hurdleAt;
    uint256 openShare; // WAD part of the capital AT WORK at the epoch open that was outside. NOT held against the ranges
}

// a depositor book. every one is the same kind of thing, book 0 just exists from the start
struct Book {
    uint128 reserveL; // its passive full-range position
    uint256 units; // internal ledger, nothing transferable
    uint256 escrow; // fee units still vesting, part of `units`
    uint256 cash0; // loose tokens that belong to this book
    uint256 cash1;
    uint256 bank0; // fees collected since the last poke, the poker gets a cut. already inside cash
    uint256 bank1;
    uint256 out0; // what its OPEN sleeves have outside, at cost. a running total so nothing has to add it up
    uint256 out1;
}

struct Range {
    int24 lo;
    int24 hi;
    uint128 L;
}

// when a swap may run a sleeve's strategy on its own. one slot
struct AutoRule {
    int24 trigger; // ticks the pool must have moved since the last run that worked. 0 = off
    int24 lastTick;
    uint32 cooldown; // seconds between tries
    uint40 lastAt;
}

struct Sleeve {
    address curator;
    uint32 id; // never reused, so nothing keyed by it can leak to a later sleeve
    uint8 book;
    bool active;
    bool fresh; // joined (or was stopped) mid epoch: sits out until the next poke
    address strategy; // the only address that may use lp/swap, and only inside a session
    Range[] ranges;
    uint256 idle0; // owned by the sleeve, sitting in the hook
    uint256 idle1;
    uint256 credit0; // fees already moved to book cash this epoch, still count for the score
    uint256 credit1;
    uint256 W; // betting wealth, WAD
    uint256 c; // executed fraction, fixed when the epoch opens
    // score baseline
    uint256 v0;
    int256 carry; // pnl explained by token0 exposure up to the last mark
    int256 token0Value; // exposure since the last mark, token1 units
    uint160 mark;
    // the longer limit: how far its REAL return is ahead of (or behind) full range, price moves left in. both are
    // fading sums, old epochs count less as time goes by. lagTime is the seconds lagSum stands for
    int256 lagSum;
    uint256 lagTime;
    uint256 lossUsed; // what sessions have given away this epoch
    // fee side
    int256 cumG;
    int256 peakG;
    uint256 feeOut; // units released to the curator and not yet netted
    uint256 debt;
    uint256 bond;
    uint256 bondUnlock;
    // since the epoch opened. only a BAD score looks at these (see _score)
    uint64 peak; // most of its allowance that was in the pool after any run this epoch
    uint64 runLost; // what runs gave away, as a share of its allowance. tokens moving in or out dont shrink it
}

// what a book has lost to runs lately. a share of the book, WAD. refills with time
struct RunSpend {
    uint192 used;
    uint64 at;
}

// the yardstick for one epoch: full range from the opening price
struct Bench {
    uint160 sqrtR; // reference price at the open. 0 = no epoch yet
    uint256 g0; // global fee growth then
    uint256 g1;
    uint40 openedAt;
}

struct Tranche {
    uint128 sh;
    uint40 vestAt;
}

struct Config {
    uint256 w0;
    uint256 mCap;
    uint256 b;
    uint256 stressShare; // most a sleeve may lose in the gap, as a WAD share of its book
    uint256 sqUp;
    uint256 sqDn;
    uint256 maxAge;
    uint256 tau;
    uint256 freezeAfter;
    uint256 minBond;
    uint256 leak; // WAD share of its baseline a sleeve may give away per epoch
    uint256 bondNotice;
    uint256 pokeGate;
    uint256 pokeBackstop;
    uint256 pokeCooldown;
    uint256 pokeRewardBps;
    uint256 feePhi;
    uint256 vestSecs;
    uint256 sessionDev; // pool vs feed gap allowed at every lp/swap
    uint24 baseFee;
    uint24 capFee;
    uint256 alpha;
    uint256 behindPerYear; // most a sleeve may trail full range, WAD per year, and still earn. type(uint256).max = off
    uint256 behindWindow; // seconds. roughly how far back that looks
    uint256 runLossPerDay; // most a book may lose to its sleeves runs per day, WAD share. type(uint256).max = off
    uint256 marginMaxS2; // refuse new sleeves while the pool's participation margin s^2 is above this. 0 = gate off
    uint256 marginBar; // seconds between margin samples. the window is eight of them
}
