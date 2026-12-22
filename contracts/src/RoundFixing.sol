// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;
import {IFixing, IRounds} from "./interfaces/IFixing.sol";

/// @notice First complete observation at or after expiry, bracketed by adjacent rounds.
/// A missing round or phase transition fails closed. Requires a direct asset/quote feed.
contract RoundFixing is IFixing {
    IRounds public immutable feed;
    uint64 public immutable window;
    uint256 public immutable divisor;
    uint8 public immutable feedDecimals;
    error InvalidObservation();

    constructor(IRounds source, uint64 delay) {
        uint8 d = source.decimals();
        if (d < 6 || d > 18 || delay == 0) revert InvalidObservation();
        feed = source;
        feedDecimals = d;
        window = delay;
        divisor = 10 ** (d - 6);
    }

    function priceAt(uint64 maturity, uint80 round) external view returns (uint128) {
        if (feed.decimals() != feedDecimals || block.timestamp < maturity || uint64(round) < 2) {
            revert InvalidObservation();
        }
        (uint80 id, int256 value,, uint256 time, uint80 answered) = feed.getRoundData(round);
        (uint80 prev, int256 last,, uint256 beforeTime, uint80 prior) = feed.getRoundData(round - 1);
        if (
            id != round || answered < id || prev != round - 1 || prior < prev || beforeTime == 0 || last <= 0
                || value <= 0 || time > block.timestamp || beforeTime >= maturity || time < maturity
                || maturity - beforeTime > window || time - maturity > window
        ) revert InvalidObservation();
        uint256 price = uint256(value) / divisor;
        if (price == 0 || price > type(uint128).max) revert InvalidObservation();
        return uint128(price);
    }
}
