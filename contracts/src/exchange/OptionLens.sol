// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Series, BadPage} from "./BookTypes.sol";
import {ClearingHouse} from "./ClearingHouse.sol";
import {OptionMath} from "./OptionMath.sol";
import {OptionReserve} from "./OptionReserve.sol";
import {OptionBook} from "./OptionBook.sol";

/// @notice Bounded, fixed-width projections for block-pinned RPC snapshots.
/// Position reads go directly from the wallet to this contract without an API account query.
contract OptionLens {
    struct Row {
        bytes32 key;
        uint64 expiry;
        uint64 strike;
        bool isCall;
        address vault;
        uint64 issued;
        uint128 outstanding;
        bool recorded;
        uint128 fixing;
        bool allocated;
        uint128 longPool;
        uint64 redeemedLong;
        uint64 redeemedShort;
    }

    struct WalletRow {
        bytes32 key;
        uint64 longs;
        uint64 shorts;
        uint64 forSale;
        bool longPaid;
        bool shortPaid;
        uint128 longDue;
        uint128 shortDue;
        uint128 longReceived;
        uint128 shortReceived;
    }

    OptionBook public immutable book;
    ClearingHouse public immutable clearing;

    constructor(OptionBook target) {
        book = target;
        clearing = target.clearing();
    }

    function summary()
        external
        view
        returns (
            address market,
            address manager,
            address btc,
            address usd,
            address oracle,
            address house,
            address settlement,
            uint256 seriesCount,
            uint256 orderCount,
            uint256 tradeCount,
            uint256 escrowed,
            uint256 lockedBase,
            uint256 lockedQuote
        )
    {
        return (
            address(book),
            address(book.manager()),
            book.underlying(),
            address(book.quote()),
            address(book.oracle()),
            address(clearing),
            address(clearing.settlement()),
            book.seriesCount(),
            book.orderCount(),
            book.tradeCount(),
            book.escrowed(),
            clearing.lockedBase(),
            clearing.lockedQuote()
        );
    }

    function instruments(uint256 start, uint256 count) external view returns (Row[] memory rows) {
        Series[] memory list = book.seriesPage(start, count);
        rows = new Row[](list.length);
        for (uint256 i; i < list.length; ++i) {
            Series memory s = list[i];
            Row memory r;
            r.key = OptionMath.key(s);
            r.expiry = s.expiry;
            r.strike = s.strike;
            r.isCall = s.isCall;
            (r.recorded,, r.fixing) = clearing.settlement().observation(s.expiry);
            OptionReserve v = clearing.vault(r.key);
            if (address(v) != address(0)) {
                r.vault = address(v);
                r.issued = v.totalLots();
                r.outstanding = v.outstanding();
                r.allocated = v.fixedPrice();
                r.longPool = v.longPool();
                r.redeemedLong = v.redeemedLong();
                r.redeemedShort = v.redeemedShort();
            }
            rows[i] = r;
        }
    }

    function positions(address account, bytes32[] calldata keys) external view returns (WalletRow[] memory rows) {
        if (keys.length > 64) revert BadPage();
        rows = new WalletRow[](keys.length);
        for (uint256 i; i < keys.length; ++i) {
            WalletRow memory r;
            r.key = keys[i];
            OptionReserve v = clearing.vault(r.key);
            if (address(v) != address(0)) {
                (r.longs, r.shorts, r.longPaid, r.shortPaid) = v.position(account);
                if (block.timestamp < v.expiry()) r.forSale = book.reservedLong(r.key, account);
                (, r.longDue) = v.claimable(account, true);
                (, r.shortDue) = v.claimable(account, false);
                if (r.longPaid) r.longReceived = v.longReceived(account);
                if (r.shortPaid) r.shortReceived = v.shortReceived(account);
            }
            rows[i] = r;
        }
    }
}
