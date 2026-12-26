// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {RoundFixing} from "../RoundFixing.sol";
import {IRounds, IFixing} from "../interfaces/IFixing.sol";

// Wire types from Chainlink CCIP Client. Only data messages paying the fee in native test ETH.
struct TokenAmount {
    address token;
    uint256 amount;
}

struct Outbound {
    bytes receiver;
    bytes data;
    TokenAmount[] tokenAmounts;
    address feeToken;
    bytes extraArgs;
}

struct Inbound {
    bytes32 messageId;
    uint64 sourceChainSelector;
    bytes sender;
    bytes data;
    TokenAmount[] destTokenAmounts;
}

interface ICCIPRouter {
    function getFee(uint64 destination, Outbound calldata message) external view returns (uint256);
    function ccipSend(uint64 destination, Outbound calldata message) external payable returns (bytes32);
}

interface IReceiveData {
    function ccipReceive(Inbound calldata message) external;
}

interface IAggregator is IRounds {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// @notice Arbitrum Sepolia BTC/USD. One test USDC is one USD by convention.
/// @dev Only an adjacent, positive pair bracketing expiry determines settlement.
/// The latest price is for display, never a fallback for missing historical data.
contract ChainlinkFixing is RoundFixing {
    uint64 public constant DESTINATION = 2032988798112970440;
    uint64 public constant RETRY = 1 hours;
    ICCIPRouter public immutable router;

    struct Dispatch {
        bytes32 messageId;
        uint64 sentAt;
    }
    mapping(address => mapping(uint64 => Dispatch)) public sent;
    error BadRoute();
    error RelayPending();
    error BadFee();
    event Published(
        address indexed receiver,
        uint64 indexed expiry,
        uint80 round,
        uint128 price,
        bytes32 indexed messageId,
        uint256 fee
    );

    constructor(IRounds source, address gateway) RoundFixing(source, 1 hours) {
        if ((block.chainid != 421614 && block.chainid != 31337) || gateway.code.length == 0 || feedDecimals != 8) {
            revert BadRoute();
        }
        router = ICCIPRouter(gateway);
    }

    function latest() public view returns (uint80 round, uint128 price, uint64 updatedAt) {
        (uint80 id, int256 value,, uint256 time, uint80 answered) = IAggregator(address(feed)).latestRoundData();
        if (
            feed.decimals() != feedDecimals || uint64(id) == 0 || answered < id || time == 0 || time > block.timestamp
                || value <= 0
        ) revert InvalidObservation();
        uint256 normalized = uint256(value) / divisor;
        if (normalized == 0 || normalized > type(uint128).max) revert InvalidObservation();
        return (id, uint128(normalized), uint64(time));
    }

    /// @notice Off-chain search helper. priceAt rechecks the supplied hint in the actual transaction.
    /// A phase change, missing neighbor or outage is never replaced with an arbitrary round.
    function locate(uint64 expiry) external view returns (uint80 round, uint128 price) {
        (uint80 high,, uint64 time) = latest();
        if (time < expiry) revert InvalidObservation();
        uint80 low = (high >> 64) << 64 | 1;
        while (low < high) {
            uint80 mid = low + (high - low) / 2;
            (uint80 id,,, uint256 at,) = feed.getRoundData(mid);
            if (id != mid || at == 0) revert InvalidObservation();
            if (at < expiry) low = mid + 1;
            else high = mid;
        }
        return (low, this.priceAt(expiry, low));
    }

    function message(address receiver, uint64 expiry, uint80 round, uint128 price)
        private
        pure
        returns (Outbound memory)
    {
        if (receiver == address(0) || expiry == 0 || expiry % 60 != 0) revert BadRoute();
        return Outbound(
            abi.encode(receiver),
            abi.encode(expiry, round, price),
            new TokenAmount[](0),
            address(0),
            abi.encodeWithSelector(0x181dcf10, uint256(210000), true)
        );
    }

    function relayFee(address receiver, uint64 expiry, uint80 round) external view returns (uint256) {
        return router.getFee(DESTINATION, message(receiver, expiry, round, this.priceAt(expiry, round)));
    }

    /// @notice Anyone can pay the native test fee. Callers cannot provide the price or message bytes.
    function relay(address receiver, uint64 expiry, uint80 round) external payable returns (bytes32 id) {
        Dispatch storage prior = sent[receiver][expiry];
        if (prior.sentAt != 0 && block.timestamp < prior.sentAt + RETRY) revert RelayPending();
        uint128 price = this.priceAt(expiry, round);
        Outbound memory payload = message(receiver, expiry, round, price);
        uint256 fee = router.getFee(DESTINATION, payload);
        if (msg.value < fee || fee == 0) revert BadFee();
        prior.sentAt = uint64(block.timestamp);
        id = router.ccipSend{value: fee}(DESTINATION, payload);
        if (id == bytes32(0)) revert BadRoute();
        prior.messageId = id;
        emit Published(receiver, expiry, round, price, id, fee);
        if (msg.value > fee) {
            (bool ok,) = msg.sender.call{value: msg.value - fee}("");
            if (!ok) revert BadFee();
        }
    }
}

/// @notice A single trusted CCIP route to Robinhood Chain Testnet. Data only, no operator override.
contract CCIPFixing is IFixing, IReceiveData {
    address public immutable router;
    address public immutable source;
    uint64 public constant ORIGIN = 3478487238524512106;

    struct Report {
        uint80 round;
        uint128 price;
        bytes32 messageId;
    }
    mapping(uint64 => Report) public report;
    event Delivered(uint64 indexed expiry, uint80 round, uint128 price, bytes32 indexed messageId);
    error BadRoute();
    error InvalidReport();

    constructor(address gateway, address publisher) {
        if ((block.chainid != 46630 && block.chainid != 31337) || gateway.code.length == 0 || publisher == address(0)) {
            revert BadRoute();
        }
        router = gateway;
        source = publisher;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == type(IReceiveData).interfaceId || id == 0x01ffc9a7;
    }

    function ccipReceive(Inbound calldata m) external {
        if (
            msg.sender != router || m.sourceChainSelector != ORIGIN || m.destTokenAmounts.length != 0
                || m.sender.length != 32 || abi.decode(m.sender, (address)) != source || m.data.length != 96
                || m.messageId == bytes32(0)
        ) revert BadRoute();
        (uint64 expiry, uint80 round, uint128 price) = abi.decode(m.data, (uint64, uint80, uint128));
        if (expiry == 0 || expiry > block.timestamp || expiry % 60 != 0 || price == 0 || uint64(round) < 2) {
            revert InvalidReport();
        }
        Report storage r = report[expiry];
        if (r.price != 0) {
            if (r.price != price || r.round != round) revert InvalidReport();
            return;
        }
        report[expiry] = Report(round, price, m.messageId);
        emit Delivered(expiry, round, price, m.messageId);
    }

    function priceAt(uint64 maturity, uint80 round) external view returns (uint128) {
        Report memory r = report[maturity];
        if (maturity > block.timestamp || r.price == 0 || round != r.round) revert InvalidReport();
        return r.price;
    }
}
