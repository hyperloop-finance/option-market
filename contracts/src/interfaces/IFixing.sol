// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

/// @dev Fixed per-market oracle. Price in quote atoms per whole underlying.
interface IFixing {
    function priceAt(uint64 maturity, uint80 round) external view returns (uint128);
}

interface IRounds {
    function decimals() external view returns (uint8);
    function getRoundData(uint80) external view returns (uint80, int256, uint256, uint256, uint80);
}
