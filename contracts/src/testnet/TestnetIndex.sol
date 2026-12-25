// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFixing} from "../interfaces/IFixing.sol";

/// @notice A public deterministic scenario, never a market price. Testnets only.
/// The UI shows the entire future fixing before any order is submitted.
/// Repeat a triangle from 76,000 to 84,000 tUSDC and back over six hours.
/// Different expiries exercise both payout paths, including strikes exactly at the fixing.
contract TestnetIndex is IFixing {
    error WrongNetwork();
    error InvalidObservation();

    constructor() {
        if (block.chainid != 421614 && block.chainid != 46630 && block.chainid != 31337) revert WrongNetwork();
    }

    function scenario(uint64 time) public pure returns (uint128) {
        uint128 elapsed = time % 6 hours;
        if (elapsed > 3 hours) elapsed = 6 hours - elapsed;
        return 76_000e6 + 8_000e6 * elapsed / 3 hours;
    }

    function priceAt(uint64 maturity, uint80 round) external view returns (uint128) {
        if (block.timestamp < maturity || round != 1) revert InvalidObservation();
        return scenario(maturity);
    }
}
