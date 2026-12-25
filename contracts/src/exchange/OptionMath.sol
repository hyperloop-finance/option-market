// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Series, InvalidTerms} from "./BookTypes.sol";

/// @dev A lot is 100,000 satoshis. Strike and premium tick is 0.01 USDC.
/// This makes collateral and premium exact under every admissible split.
library OptionMath {
    uint64 internal constant TICK = 10_000;
    uint64 internal constant SATS = 100_000;
    uint64 internal constant LOTS_PER_BTC = 1_000;

    function key(Series memory s) internal pure returns (bytes32) {
        return keccak256(abi.encode(s.expiry, s.strike, s.isCall));
    }

    function checkPrice(uint64 value) internal pure {
        if (value == 0 || value % TICK != 0) revert InvalidTerms();
    }

    // Both operands are at most 64 bits. Prices are divisible by 1,000.
    function cash(uint64 price, uint64 lots) internal pure returns (uint128) {
        return uint128(price) * lots / LOTS_PER_BTC;
    }

    function collateral(Series memory s, uint64 lots) internal pure returns (uint128) {
        return s.isCall ? uint128(SATS) * lots : cash(s.strike, lots);
    }

    /// @dev Round the entire series once. Put in USDC atoms, covered call in satoshis.
    /// For calls the zero-price case returns before the division.
    function payout(Series memory s, uint64 lots, uint128 price) internal pure returns (uint128) {
        if (lots == 0) return 0;
        if (s.isCall) {
            if (price <= s.strike) return 0;
            return ceil(uint256(collateral(s, lots)) * (price - s.strike), price);
        }
        if (price >= s.strike) return 0;
        return ceil(uint256(lots) * (s.strike - price), LOTS_PER_BTC);
    }

    function ceil(uint256 value, uint128 denominator) private pure returns (uint128) {
        uint256 result = (value - 1) / denominator + 1;
        if (result > type(uint128).max) revert InvalidTerms();
        return uint128(result);
    }

    /// @dev Cumulative quotas telescope. No more than one atom of rounding per holder.
    function share(uint128 entitlement, uint64 total, uint64 paid, uint64 lots) internal pure returns (uint128) {
        return uint128(uint256(entitlement) * (paid + lots) / total - uint256(entitlement) * paid / total);
    }
}
