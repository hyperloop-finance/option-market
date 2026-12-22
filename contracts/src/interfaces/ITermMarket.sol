// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "./IToken.sol";
import {IPositionManager} from "./IUniswapV3.sol";
import {IFixing} from "./IFixing.sol";
import {ISeriesVault} from "./ISeriesVault.sol";
import {ITermSettlement} from "./ITermSettlement.sol";

interface ITermMarket {
    // Ordinals and tuple order are part of the original client ABI.
    enum State {
        Missing,
        Open,
        Cancelled,
        Active,
        Claimable,
        Closed
    }

    struct Order {
        address writer;
        address buyer; // zero until fill
        address restrictedTo; // e.g. a loan escrow
        uint256 tokenId;
        uint128 liquidity;
        uint128 quantity;
        uint128 strike;
        uint128 premium;
        uint64 maturity;
        uint64 deadline;
        uint128 reserve;
        uint128 fixing;
        uint128 payout;
        State state;
        bool buyerPaid;
        bool writerPaid;
    }

    error BadTerms();
    error Ineligible();
    error WrongState();
    error Unauthorized();
    error TransferMismatch();
    error Reentered();

    error InvalidSignature();
    error NonceUnavailable();

    struct Offer {
        address writer;
        address buyer;
        uint256 tokenId;
        uint128 liquidity;
        uint128 quantity;
        uint128 strike;
        uint128 premium;
        uint64 maturity;
        uint64 deadline;
        uint256 nonce;
    }

    function manager() external view returns (IPositionManager);
    function quote() external view returns (IToken);
    function underlying() external view returns (address);
    function oracle() external view returns (IFixing);
    function settlement() external view returns (ITermSettlement);
    function count() external view returns (uint256);
    function locked() external view returns (uint256);
    function listingOf(uint256 tokenId) external view returns (uint256);
    function vaultOf(uint256 id) external view returns (ISeriesVault);
    function order(uint256 id) external view returns (Order memory);
    function page(uint256 start, uint256 size) external view returns (Order[] memory);
    function instrumentId(uint128 strike, uint64 maturity) external view returns (bytes32);
    function unsettledQuantity(bytes32 instrument) external view returns (uint256);
    function cost(uint128 quantity, uint128 price) external pure returns (uint128);
    function inspect(uint256 tokenId) external view returns (address, uint128, bool, bool);

    function list(
        uint256 tokenId,
        uint128 liquidity,
        uint128 quantity,
        uint128 strike,
        uint128 premium,
        uint64 maturity,
        uint64 deadline,
        address restrictedTo
    ) external returns (uint256);
    function cancel(uint256 id) external;
    function fill(uint256 id) external;

    function hashOffer(Offer calldata offer) external view returns (bytes32);
    function nonceUsed(address writer, uint256 nonce) external view returns (bool);
    function invalidateNonce(uint256 nonce) external;
    function fillSigned(Offer calldata offer, bytes calldata signature) external returns (uint256);

    function finalizePrice(uint256 id, uint80 round) external;
    function allocate(uint256 id) external;
    function finalize(uint256 id, uint80 round) external;
    function claim(uint256 id, bool buyerSide) external;
}
