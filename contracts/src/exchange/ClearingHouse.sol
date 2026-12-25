// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IFixing} from "../interfaces/IFixing.sol";
import {IToken} from "../interfaces/IToken.sol";
import {TermSettlement} from "../settlement/TermSettlement.sol";
import {OptionMath} from "./OptionMath.sol";
import {OptionReserve} from "./OptionReserve.sol";
import {Series, InvalidPhase, NotAuthorized} from "./BookTypes.sol";

/// @notice Owns the vault factory and aggregate accounting. Never holds user assets.
/// All strikes and both option types use a single observation per expiry.
contract ClearingHouse {
    address public immutable book;
    IToken public immutable base;
    IToken public immutable quote;
    TermSettlement public immutable settlement;
    mapping(bytes32 => OptionReserve) public vault;
    uint256 public lockedBase;
    uint256 public lockedQuote;

    event Opened(bytes32 indexed key, address indexed reserve, address indexed asset);
    event Allocated(bytes32 indexed key, uint128 price, uint128 longPool, uint128 shortPool);
    event Claimed(bytes32 indexed key, address indexed account, bool longSide, uint128 amount);

    constructor(IToken btc, IToken cash, IFixing oracle) {
        book = msg.sender;
        base = btc;
        quote = cash;
        settlement = new TermSettlement(oracle);
    }

    modifier authorized() {
        if (msg.sender != book) revert NotAuthorized();
        _;
    }

    function prepare(Series calldata s) external authorized returns (OptionReserve v, uint256 balance) {
        bytes32 key = OptionMath.key(s);
        v = vault[key];
        IToken token = s.isCall ? base : quote;
        if (address(v) == address(0)) {
            v = new OptionReserve(token, s);
            vault[key] = v;
            emit Opened(key, address(v), address(token));
        }
        balance = token.balanceOf(address(v));
    }

    function credit(Series calldata s, address buyer, address writer, uint32 lots, uint256 priorBalance)
        external
        authorized
    {
        OptionReserve v = vault[OptionMath.key(s)];
        v.issue(buyer, writer, lots, priorBalance);
        uint128 amount = OptionMath.collateral(s, lots);
        if (s.isCall) lockedBase += amount;
        else lockedQuote += amount;
    }

    function resale(bytes32 key, address seller, address buyer, uint32 lots) external authorized {
        vault[key].sell(seller, buyer, lots);
    }

    function finalize(bytes32 key, uint80 round) external authorized {
        OptionReserve v = vault[key];
        if (address(v) == address(0)) revert InvalidPhase();
        uint64 expiry = v.expiry();
        (bool recorded,, uint128 price) = settlement.observation(expiry);
        if (!recorded) price = settlement.record(expiry, round);
        v.allocate(price);
        uint128 pool = v.longPool();
        emit Allocated(key, price, pool, v.outstanding() - pool);
    }

    function claim(bytes32 key, address account, bool longSide) external authorized {
        OptionReserve v = vault[key];
        if (address(v) == address(0)) revert InvalidPhase();
        uint128 amount = v.pay(account, longSide);
        if (v.isCall()) lockedBase -= amount;
        else lockedQuote -= amount;
        emit Claimed(key, account, longSide, amount);
    }
}
