// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ITermMarket} from "../interfaces/ITermMarket.sol";

/// @dev Quantity in satoshis, prices and amounts in quote atoms (6 decimals).
library PutMath {
    uint256 internal constant UNIT = 1e8;

    function cost(uint128 quantity, uint128 price) internal pure returns (uint128) {
        uint256 product = uint256(quantity) * price;
        uint256 rounded = product == 0 ? 0 : (product - 1) / UNIT + 1;
        if (rounded > type(uint128).max) revert ITermMarket.BadTerms();
        return uint128(rounded);
    }

    function payout(uint128 quantity, uint128 strike, uint128 price) internal pure returns (uint128) {
        return price >= strike ? 0 : cost(quantity, strike - price);
    }
}
