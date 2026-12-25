// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {OptionBook} from "../exchange/OptionBook.sol";
import {OptionMath} from "../exchange/OptionMath.sol";
import {Series, Request, Side, Policy, NotAuthorized, InvalidTerms, InvalidSource} from "../exchange/BookTypes.sol";
import {IToken} from "../interfaces/IToken.sol";

interface IDemoToken is IToken {
    function faucet() external;
    function approve(address to, uint256 amount) external returns (bool);
}

interface IDemoManager {
    struct MintParams {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }
    function mint(MintParams calldata params) external payable returns (uint256, uint128, uint256, uint256);
    function approve(address to, uint256 id) external;
}

/// @dev Isolated testnet maker. No privileged access to the exchange, user funds or fixing.
/// Every quoted lot must pass the same issuance checks as a wallet. No withdrawals.
/// Only test tokens from public faucets are used. Never transfer assets to this address.
contract ScenarioMaker {
    struct Level {
        uint64 strike;
        bool isCall;
        uint64 bid;
        uint64 ask;
        uint32 lots;
    }
    OptionBook public immutable book;
    address public immutable operator;
    IDemoManager private immutable manager;
    IDemoToken private immutable btc;
    IDemoToken private immutable usd;
    mapping(bytes32 => bool) public seeded;

    constructor(OptionBook market) {
        if (block.chainid != 31337 && block.chainid != 421614 && block.chainid != 46630) revert InvalidTerms();
        operator = msg.sender;
        book = market;
        manager = IDemoManager(address(market.manager()));
        btc = IDemoToken(market.underlying());
        usd = IDemoToken(address(market.quote()));
    }

    function seed(uint64 expiry, Level[] calldata levels) external {
        if (msg.sender != operator) revert NotAuthorized();
        if (levels.length == 0 || levels.length > 12) revert InvalidTerms();
        bytes32 batch = keccak256(abi.encode(expiry, levels));
        if (seeded[batch]) revert InvalidTerms();
        seeded[batch] = true;
        for (uint256 i; i < levels.length; ++i) {
            Level calldata level = levels[i];
            if (level.bid >= level.ask || level.lots == 0 || level.lots > 100) revert InvalidTerms();
            Series memory s = Series(expiry, level.strike, level.isCall);
            Request memory r = Request(s, Side.Bid, level.bid, level.lots, expiry, 0, 0, address(0));
            uint128 premium = OptionMath.cash(level.bid, level.lots);
            fund(usd, premium);
            require(usd.approve(address(book), premium));
            book.submit(r, new uint256[](0), Policy.Limit);
            r.side = Side.Write;
            r.price = level.ask;
            (r.tokenId, r.liquidityPerLot) = position(s, level.lots);
            manager.approve(address(book), r.tokenId);
            book.submit(r, new uint256[](0), Policy.Limit);
        }
    }

    /// @notice Cancel only this test maker's orders through the ordinary release path.
    function cancel(uint256[] calldata ids) external {
        if (msg.sender != operator) revert NotAuthorized();
        book.cancel(ids);
    }

    function fund(IDemoToken token, uint128 need) private {
        for (uint256 i; i < 16 && token.balanceOf(address(this)) < need; ++i) {
            token.faucet();
        }
        if (token.balanceOf(address(this)) < need) revert InvalidSource();
    }

    function position(Series memory s, uint32 lots) private returns (uint256 id, uint128 perLot) {
        IDemoToken asset = s.isCall ? btc : usd;
        bool quoteFirst = address(usd) < address(btc);
        bool first = quoteFirst != s.isCall;
        int24 lower = quoteFirst ? (first ? int24(-66600) : int24(-67800)) : (first ? int24(67200) : int24(66000));
        uint128 required = OptionMath.collateral(s, lots);
        uint128 deposit = required + required / 100 + 100;
        fund(asset, deposit);
        require(asset.approve(address(manager), deposit));
        uint128 units;
        (id, units,,) = manager.mint(
            IDemoManager.MintParams(
                quoteFirst ? address(usd) : address(btc),
                quoteFirst ? address(btc) : address(usd),
                3000,
                lower,
                lower + 600,
                first ? deposit : 0,
                first ? 0 : deposit,
                first ? deposit - 1 : 0,
                first ? 0 : deposit - 1,
                address(this),
                block.timestamp
            )
        );
        perLot = uint128((uint256(units) * OptionMath.collateral(s, 1) + deposit - 3) / (deposit - 2));
    }
}
