// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {PairShares} from "./PairShares.sol";
import {PriceBand, IUsdFeed, IV3Slot0} from "./PriceBand.sol";

interface IAavePool {
    function supply(address, uint256, address, uint16) external;
    function borrow(address, uint256, uint256, uint16, address) external;
    function repay(address, uint256, uint256, address) external returns (uint256);
    function withdraw(address, uint256, address) external returns (uint256);
    function getReserveAToken(address) external view returns (address);
    function getReserveVariableDebtToken(address) external view returns (address);
}

interface ISwapRouter02 {
    struct In {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }
    struct Out {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountOut;
        uint256 amountInMaximum;
        uint160 sqrtPriceLimitX96;
    }
    function exactInputSingle(In calldata) external returns (uint256);
    function exactOutputSingle(Out calldata) external returns (uint256);
}

// BORROWING AGAINST COLLATERAL as a pair receipt, either way round. deposit one pool token on aave, borrow the other,
// sell it back into the first, keep that. which token is the collateral is the whole strategy:
//   collateral USDC, borrow WETH  ->  a SHORT of eth
//   collateral WETH, borrow USDC  ->  a LEVERAGED LONG of eth
// a share holds: collateral + the loose proceeds - the debt. everything is in the collateral token except the debt.
// loans are flash taken from the v4 manager so any fraction opens or closes in one call, and a fraction of every
// part leaves the health factor where it was.
//  * it can be liquidated by aave. shares then just redeem for less. a share can never owe anything
//  * redeeming needs the price band and can be refused. canary exits dont care: they hand over shares
//  * if aave pauses, redeeming stops until it unpauses. shares still move
contract AaveLoopShares is PairShares, PriceBand {
    IAavePool public immutable aave;
    ISwapRouter02 public immutable router;
    IPoolManager public immutable flashFrom;
    address public immutable asset_; // the collateral, and what you join with
    address public immutable borrowed;
    bool public immutable isShort; // true: collateral is token0 (USDC), the debt is WETH
    uint256 public immutable ltvBps; // borrowed per dollar of collateral when it opens

    // usdc / weth only: token0 must be USDC, token1 WETH (the price maths assumes 6 and 18 decimals)
    constructor(
        IAavePool aave_,
        ISwapRouter02 router_,
        IPoolManager flash_,
        address usdc,
        address weth,
        IUsdFeed f,
        IV3Slot0 m,
        bool short_,
        uint256 ltvBps_
    ) PairShares(usdc, weth) PriceBand(f, m) {
        require(ltvBps_ != 0 && ltvBps_ <= 5000, "ltv");
        (aave, router, flashFrom, isShort, ltvBps) = (aave_, router_, flash_, short_, ltvBps_);
        asset_ = short_ ? usdc : weth;
        borrowed = short_ ? weth : usdc;
    }

    function collateral() public view returns (uint256) {
        return _bal(aave.getReserveAToken(asset_));
    }

    function debt() public view returns (uint256) {
        return _bal(aave.getReserveVariableDebtToken(borrowed));
    }

    // for scoring: the USDC amount (token0) that `shares` moves with, in a pool priced in WETH (token1). WETH held or
    // owed is the unit of account there, so only the USDC side counts: a short HOLDS its usdc, a long OWES it
    function exposure(uint256 shares) external view returns (int256) {
        if (totalSupply == 0) return 0;
        uint256 usdc = isShort ? collateral() + _bal(asset_) : debt();
        int256 part = int256((usdc * shares) / totalSupply);
        return isShort ? part : -part;
    }

    // how much of the collateral token `amount` of the borrowed one is worth at the feed
    function _inCollateral(uint256 amount, uint256 usd8) private view returns (uint256) {
        return isShort ? (amount * usd8) / 1e20 : (amount * 1e20) / usd8;
    }

    // and the other way
    function _inBorrowed(uint256 amount, uint256 usd8) private view returns (uint256) {
        return isShort ? (amount * 1e20) / usd8 : (amount * usd8) / 1e20;
    }

    // only the collateral side of (max0, max1) is used
    function _enter(uint256 max0, uint256 max1) internal override returns (uint256 shares) {
        uint256 most = isShort ? max0 : max1;
        uint256 usd8 = _checkedPrice();
        if (most == 0) return 0;
        uint256 supply = totalSupply;
        if (supply == 0) {
            _pull(asset_, most);
            _supply(most);
            _borrowAndSell(_inBorrowed((most * ltvBps) / 10_000, usd8), usd8);
            return most; // one share per unit of collateral put in
        }
        uint256 loose = _bal(asset_);
        uint256 coll = collateral();
        uint256 owed = debt();
        uint256 net = coll + loose - _inCollateral(owed, usd8);
        // half a percent held back for the cost of selling what is newly borrowed. whats not used goes back
        shares = (((most * 9950) / 10_000) * supply) / net;
        uint256 addColl = _up(coll, shares, supply);
        uint256 addDebt = _up(owed, shares, supply);
        uint256 keep = loose + _up(loose, shares, supply);
        _pull(asset_, most);
        // the new collateral comes before the new proceeds do, so borrow the gap for a moment
        uint256 have = _bal(asset_) - loose;
        uint256 gap = addColl > have ? addColl - have : 0;
        flashFrom.unlock(abi.encode(true, gap, abi.encode(addColl, addDebt, usd8)));
        _send(asset_, msg.sender, _bal(asset_) - keep); // underflow = the max wasnt enough
    }

    function _leave(uint256 shares, uint256 supply, address to) internal override {
        _checkedPrice(); // we trade here, dont do it into a pushed pool
        uint256 loosePart = (_bal(asset_) * shares) / supply;
        uint256 collPart = (collateral() * shares) / supply;
        uint256 debtPart = shares == supply ? debt() : _up(debt(), shares, supply);
        uint256 before = _bal(asset_);
        if (debtPart != 0) {
            // the leaver's own part is the most that can be spent buying their part of the debt back
            bytes memory rest = abi.encode(shares == supply ? type(uint256).max : collPart, loosePart + collPart);
            flashFrom.unlock(abi.encode(false, debtPart, rest));
        } else if (collPart != 0) {
            aave.withdraw(asset_, collPart, address(this));
        }
        // theirs = their loose part, plus what their collateral freed, less what buying back cost
        uint256 after_ = _bal(asset_);
        _send(asset_, to, shares == supply ? after_ : loosePart + after_ - before);
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(flashFrom), "flash");
        (bool opening, uint256 amount, bytes memory rest) = abi.decode(raw, (bool, uint256, bytes));
        if (opening) {
            (uint256 addColl, uint256 addDebt, uint256 usd8) = abi.decode(rest, (uint256, uint256, uint256));
            if (amount != 0) flashFrom.take(Currency.wrap(asset_), address(this), amount);
            _supply(addColl);
            if (addDebt != 0) _borrowAndSell(addDebt, usd8);
            if (amount != 0) _repayFlash(asset_, amount);
        } else {
            (uint256 collPart, uint256 mostIn) = abi.decode(rest, (uint256, uint256));
            flashFrom.take(Currency.wrap(borrowed), address(this), amount);
            _approve(borrowed, address(aave), amount);
            aave.repay(borrowed, amount, 2, address(this));
            aave.withdraw(asset_, collPart, address(this));
            _approve(asset_, address(router), mostIn);
            router.exactOutputSingle(ISwapRouter02.Out(asset_, borrowed, 500, address(this), amount, mostIn, 0));
            _approve(asset_, address(router), 0);
            _repayFlash(borrowed, amount);
        }
        return "";
    }

    function _repayFlash(address t, uint256 a) private {
        flashFrom.sync(Currency.wrap(t));
        _send(t, address(flashFrom), a);
        flashFrom.settle();
    }

    function _supply(uint256 a) private {
        _approve(asset_, address(aave), a);
        aave.supply(asset_, a, address(this), 0);
    }

    // borrow and sell for no less than 1% under the feed
    function _borrowAndSell(uint256 amount, uint256 usd8) private {
        aave.borrow(borrowed, amount, 2, 0, address(this));
        _approve(borrowed, address(router), amount);
        uint256 least = (_inCollateral(amount, usd8) * 9900) / 10_000;
        router.exactInputSingle(ISwapRouter02.In(borrowed, asset_, 500, address(this), amount, least, 0));
    }
}
