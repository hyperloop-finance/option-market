// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFixing} from "../interfaces/IFixing.sol";

/// @notice Deterministic demonstration only. No feed, admin or price updates.
contract TestnetFixing is IFixing {
    error WrongNetwork();
    error InvalidObservation();

    constructor() {
        if (block.chainid != 421614 && block.chainid != 46630 && block.chainid != 31337) revert WrongNetwork();
    }

    function priceAt(uint64 maturity, uint80 round) external view returns (uint128) {
        if (block.timestamp < maturity || round != 1) revert InvalidObservation();
        return 50_000e6;
    }
}
