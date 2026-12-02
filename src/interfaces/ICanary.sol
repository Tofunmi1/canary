// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Sleeve, Book, Bench, Outside} from "../lib/Types.sol";

// the whole outside surface in one place. the hook serves most of it through its selector router
interface ICanary {
    // books
    function createBook() external returns (uint8 book);
    function bootstrap(uint8 book, uint256 max0, uint256 max1, address to) external returns (uint256 units);
    function deposit(uint8 book, uint256 units, uint256 max0, uint256 max1, address to) external returns (uint256, uint256);
    function exit(uint8 book, uint256 units, address to) external;
    function refill(uint8 book) external;

    // the margin: one reading per bar, and the number it produces
    function observe() external;
    function marginS2() external view returns (uint256 s2, uint256 bars);

    // sleeves
    function openSleeve(uint8 book, address strategy, uint256 value1, uint256 bond) external returns (uint32 id);    function fund(uint32 id, uint256 value1) external;
    function release(uint32 id, uint16 bps) external;
    function setStrategy(uint32 id, address strategy) external;
    function close(uint32 id) external;
    function deleverage(uint32 id) external;
    function postBond(uint32 id, uint256 amount) external;
    function withdrawBond(uint32 id) external;

    // the session
    function run(uint32 id, bytes calldata data) external;
    function lp(int24 lo, int24 hi, int256 dL) external returns (int256 got0, int256 got1);
    function swap(bool zeroForOne, int256 amountSpecified, uint160 priceLimit) external returns (int256 got0, int256 got1);
    function inventory() external view returns (int256 a0, int256 a1);
    function positionLimit() external view returns (uint256 inPositions, uint256 cap);
    function positionCap(uint32 id) external view returns (uint256 inPositions, uint256 cap, bool ok);

    // automatic runs, off unless a curator switches a sleeve on AND the admin allowed its strategy
    function setAuto(uint32 id, int24 trigger, uint32 cooldown) external;
    function allowAuto(address strategy, bool allowed) external;
    function autoAllowed(address strategy) external view returns (bool);
    function autoRule(uint32 id) external view returns (int24 trigger, int24 lastTick, uint32 cooldown, uint40 lastAt);
    function autoCount() external view returns (uint8);

    // outside receipts (4626 vaults or pair wrappers). counted at cost, their shares handed over in kind on exit.
    // lend / redeemOutside: the curator or the sleeve's own strategy contract
    function allowReceipt(address vault, bool open) external;
    function retireReceipt(address vault) external;
    function setScoring(address vault, bool on, bool reports, uint16 hurdleBps) external;
    function scoring(address vault) external view returns (bool on, bool reports, uint16 hurdleBps);
    function lend(uint32 id, address vault, uint256 max0, uint256 max1, uint256 minShares) external;
    function redeemOutside(uint32 id, uint256 shares) external;
    function redeemParked(uint8 book, address vault, uint256 shares) external;
    function getOutside(uint32 id) external view returns (Outside memory);
    function receiptList() external view returns (address[] memory);
    function receiptSide(address vault) external view returns (uint8);
    function lendOpen(address vault) external view returns (bool);
    function parked(uint8 book, address vault) external view returns (uint256);

    // scoring
    function poke() external;
    function stop(uint32 id) external;
    function releaseVested(uint32 id) external returns (uint256 units);

    // views
    function getSleeve(uint32 id) external view returns (Sleeve memory);
    function getBook(uint8 book) external view returns (Book memory);
    function getBench() external view returns (Bench memory);
    function liveSleeves() external view returns (uint32[] memory);
    function sleeveValue(uint32 id) external view returns (uint256);
    function bookNav(uint8 book) external view returns (uint256);
    function pokeDue() external view returns (bool);
    function feesPending(uint160 sqrtR) external view returns (uint256);
    function pendingTranches(uint32 id) external view returns (uint256);
}
