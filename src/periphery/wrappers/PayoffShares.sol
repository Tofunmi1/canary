// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {PairShares} from "./PairShares.sol";

interface IRoundFeed {
    function getRoundData(uint80 id) external view returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80);
    function latestRoundData() external view returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80);
}

// OPTIONS AND CAPPED FUTURES as a pair receipt: one series = one payoff of the ETH price at one date, fully backed.
//
// a share pays between 0 and 1 unit of collateral (token0, USDC) at expiry. HOW MUCH is a straight line between up to
// six (price, payout) points, flat outside them. that one shape covers call and put spreads, capped long and short
// futures, straddle or condor like payoffs.
//
// one seller per series. for every share sold they lock 1 whole unit, the most it can ever pay, so there is no
// margin, no liquidation, no way to be owed money that isnt there. the seller names the price; nothing here prices
// anything. the buyer protects themselves with minShares.
//
// what it is NOT: not a perpetual (it ends), not exercisable or closable early (redeem reverts until settled, and
// changes nothing), payout is capped
contract PayoffShares is PairShares {
    uint256 internal constant WAD = 1e18;
    uint256 public constant SALES_CLOSE = 1 hours; // no selling this close to expiry
    uint256 public constant LATE_AFTER = 7 days;

    IRoundFeed public immutable feed; // 8 decimals, ETH / USD
    address public immutable seller;
    uint256 public immutable expiry;

    uint256[] public prices; // rising, same units as the feed
    uint256[] public payouts; // WAD share of one unit paid at each price

    uint256 public free; // the seller's collateral not backing any share
    uint256 public ask; // price of a share, WAD share of one unit. 0 = not selling

    bool public settled;
    uint256 public settlePayout; // WAD, per share

    error NotSeller();
    error BadShape();
    error Closed();
    error TooEarly();
    error AlreadySettled();
    error WrongRound();

    event Settled(uint256 price, uint256 payoutWad);

    constructor(
        address usdc,
        address weth,
        IRoundFeed feed_,
        address seller_,
        uint256 expiry_,
        uint256[] memory prices_,
        uint256[] memory payouts_
    ) PairShares(usdc, weth) {
        uint256 n = prices_.length;
        if (n < 2 || n > 6 || payouts_.length != n || expiry_ <= block.timestamp + SALES_CLOSE) revert BadShape();
        for (uint256 i; i < n; ++i) {
            if (payouts_[i] > WAD || (i != 0 && prices_[i] <= prices_[i - 1])) revert BadShape();
        }
        (feed, seller, expiry) = (feed_, seller_, expiry_);
        (prices, payouts) = (prices_, payouts_);
    }

    // what one share pays if the price at expiry is `price`, WAD
    function payoutAt(uint256 price) public view returns (uint256) {
        uint256 n = prices.length;
        if (price <= prices[0]) return payouts[0];
        for (uint256 i = 1; i < n; ++i) {
            if (price > prices[i]) continue;
            uint256 x = price - prices[i - 1];
            uint256 w = prices[i] - prices[i - 1];
            uint256 a = payouts[i - 1];
            uint256 b = payouts[i];
            // rounds toward the lower end, in the seller's favour by at most a wei
            return b >= a ? a + ((b - a) * x) / w : a - _up(a - b, x, w);
        }
        return payouts[n - 1];
    }

    // ---------------------------------------------------------------- the seller

    modifier onlySeller() {
        if (msg.sender != seller) revert NotSeller();
        _;
    }

    function addCollateral(uint256 a) external onlySeller once {
        _pull(token0, a);
        free += a;
    }

    // only what backs nothing. after settlement that includes everything the buyers didnt win
    function takeCollateral(uint256 a) external onlySeller once {
        free -= a;
        _send(token0, seller, a);
    }

    function setAsk(uint256 ask_) external onlySeller {
        if (ask_ > WAD) revert BadShape();
        ask = ask_;
    }

    // ---------------------------------------------------------------- buying

    // only max0 (dollars) is used. buys what that pays for at the ask, or what is left. the premium goes to the seller
    function _enter(uint256 max0, uint256) internal override returns (uint256 shares) {
        if (block.timestamp + SALES_CLOSE >= expiry || ask == 0) revert Closed();
        shares = (max0 * WAD) / ask;
        if (shares > free) shares = free;
        if (shares == 0) return 0;
        free -= shares; // locked: one unit behind every share
        uint256 cost = _up(shares, ask, WAD);
        _pull(token0, cost);
        _send(token0, seller, cost);
    }

    // ---------------------------------------------------------------- the end

    // anyone. the price that counts is the FIRST feed round at or after expiry, so nobody gets to pick their moment.
    // the caller names it and we check it and the one before
    function settle(uint80 round) external once {
        if (block.timestamp < expiry) revert TooEarly();
        (, int256 answer,, uint256 at,) = feed.getRoundData(round);
        (,,, uint256 before,) = feed.getRoundData(round - 1);
        if (answer <= 0 || at < expiry || before == 0 || before >= expiry) revert WrongRound();
        _settle(uint256(answer));
    }

    // if that cant be proved (chainlink starts a new round numbering now and then) nothing stays locked for ever:
    // a week later the latest price will do
    function settleLate() external once {
        if (block.timestamp < expiry + LATE_AFTER) revert TooEarly();
        (, int256 answer,,,) = feed.latestRoundData();
        if (answer <= 0) revert WrongRound();
        _settle(uint256(answer));
    }

    function _settle(uint256 price) private {
        if (settled) revert AlreadySettled();
        settled = true;
        settlePayout = payoutAt(price);
        // set aside what the buyers are owed, the rest of the locked units is the seller's again
        free += totalSupply - _up(totalSupply, settlePayout, WAD);
        emit Settled(price, settlePayout);
    }

    // redeem. before settlement it reverts and nothing happens, which is all canary needs from it
    function _leave(uint256 shares, uint256, address to) internal override {
        if (!settled) revert TooEarly();
        _send(token0, to, (shares * settlePayout) / WAD);
    }
}
