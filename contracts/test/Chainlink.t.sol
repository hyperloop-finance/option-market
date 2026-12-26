// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ChainlinkFixing, CCIPFixing, Outbound, Inbound, TokenAmount} from "../src/settlement/ChainlinkFixing.sol";
import {IRounds} from "../src/interfaces/IFixing.sol";
import {TermSettlement} from "../src/settlement/TermSettlement.sol";

interface PriceVm {
    function warp(uint256) external;
    function expectRevert() external;
    function prank(address) external;
    function deal(address, uint256) external;
    function chainId(uint256) external;
}

// Model the two external dependencies only. The publisher, receiver and settlement are real.
contract HistoricalBTC {
    uint80 public constant PHASE = uint80(1) << 64;
    uint8 public decimals = 8;
    uint80 public last = PHASE + 5;
    int256 public answer = 49_301_23456789;
    uint256 public timestamp = 1800;

    function change(uint8 d, uint80 id, int256 value, uint256 time) external {
        decimals = d;
        last = id;
        answer = value;
        timestamp = time;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (last, answer, timestamp, timestamp, last);
    }

    function getRoundData(uint80 r) external view returns (uint80, int256, uint256, uint256, uint80) {
        require(r > PHASE && r <= last);
        uint256 t = r == last ? timestamp : 1200 + uint64(r) * 120;
        return (r, r == last ? answer : int256(49_000e8) + int256(uint256(uint64(r))) * 1e8, t, t, r);
    }
}

contract MessageTransport {
    bytes private payload;
    address private sender;
    address private destination;

    function getFee(uint64 selector, Outbound calldata m) external pure returns (uint256) {
        require(selector == 2032988798112970440 && m.tokenAmounts.length == 0 && m.feeToken == address(0));
        return 100;
    }

    function ccipSend(uint64 selector, Outbound calldata m) external payable returns (bytes32) {
        require(selector == 2032988798112970440 && msg.value == 100);
        require(bytes4(m.extraArgs) == 0x181dcf10);
        (uint256 gasLimit, bool outOfOrder) = abi.decode(m.extraArgs[4:], (uint256, bool));
        require(gasLimit >= 130000 && outOfOrder);
        payload = m.data;
        sender = msg.sender;
        destination = abi.decode(m.receiver, (address));
        return bytes32(uint256(17));
    }

    function deliver() external {
        CCIPFixing(destination)
            .ccipReceive(
                Inbound(bytes32(uint256(17)), 3478487238524512106, abi.encode(sender), payload, new TokenAmount[](0))
            );
    }
}

contract ChainlinkTest {
    PriceVm constant vm = PriceVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint80 constant P = uint80(1) << 64;
    HistoricalBTC feed;
    MessageTransport transport;
    ChainlinkFixing source;
    CCIPFixing remote;
    receive() external payable {}

    function setUp() public {
        vm.warp(1900);
        vm.deal(address(this), 1 ether);
        feed = new HistoricalBTC();
        transport = new MessageTransport();
        source = new ChainlinkFixing(IRounds(address(feed)), address(transport));
        remote = new CCIPFixing(address(transport), address(source));
    }

    function testLatestNormalizesEightDecimalBTCAndPreservesRoundAndTime() external view {
        (uint80 r, uint128 value, uint64 at) = source.latest();
        require(r == P + 5 && value == 49_301_234567 && at == 1800);
    }

    function testFindFirstUpdateAtAndAfterExpiryEvenWhenQueriedMuchLater() external {
        vm.warp(100 days);
        (uint80 r, uint128 value) = source.locate(1440);
        require(r == P + 2 && value == 49_002e6);
        (r, value) = source.locate(1500);
        require(r == P + 3 && value == 49_003e6);
        vm.expectRevert();
        source.priceAt(1500, P + 4);
    }

    function testMissingBracketIncompleteFutureAndPhaseBoundaryStayUnsettled() external {
        vm.expectRevert();
        source.locate(1860);
        vm.expectRevert();
        source.locate(1320);
        vm.expectRevert();
        source.locate(1920);
        feed.change(8, P + 5, -1, 1800);
        vm.expectRevert();
        source.latest();
        feed.change(8, P + 5, 49_000e8, 1901);
        vm.expectRevert();
        source.latest();
        feed.change(9, P + 5, 49_000e8, 1800);
        vm.expectRevert();
        source.latest();
        vm.expectRevert();
        source.priceAt(1500, P + 3);
    }

    function testLargeGapCannotBecomeSettlement() external {
        vm.warp(12_000);
        feed.change(8, P + 5, 50_000e8, 11_000);
        vm.expectRevert();
        source.locate(6_000);
    }

    function testDirectAndCCIPHaveOneIdenticalExpiryPriceAndRefundExcess() external {
        TermSettlement direct = new TermSettlement(source);
        TermSettlement relayed = new TermSettlement(remote);
        uint128 fixing = direct.record(1500, P + 3);
        require(fixing == 49_003e6);
        uint256 fee = source.relayFee(address(remote), 1500, P + 3);
        uint256 beforeBalance = address(this).balance;
        bytes32 sent = source.relay{value: fee + 90}(address(remote), 1500, P + 3);
        require(beforeBalance - address(this).balance == 100 && address(source).balance == 0);
        vm.expectRevert();
        relayed.record(1500, P + 3);
        transport.deliver();
        transport.deliver();
        require(relayed.record(1500, P + 3) == fixing);
        (uint80 round, uint128 value, bytes32 received) = remote.report(1500);
        require(round == P + 3 && value == fixing && sent == received);
        vm.expectRevert();
        remote.priceAt(1500, P + 2);
        vm.expectRevert();
        remote.priceAt(1560, P + 3);
    }

    function testRelayValidatesRoundFeeAndRetryDelay() external {
        vm.expectRevert();
        source.relay{value: 100}(address(remote), 1500, P + 4);
        vm.expectRevert();
        source.relay{value: 99}(address(remote), 1500, P + 3);
        source.relay{value: 100}(address(remote), 1500, P + 3);
        (bytes32 id, uint64 at) = source.sent(address(remote), 1500);
        require(id == bytes32(uint256(17)) && at == 1900);
        vm.expectRevert();
        source.relay{value: 100}(address(remote), 1500, P + 3);
        vm.warp(5501);
        source.relay{value: 100}(address(remote), 1500, P + 3);
    }

    function testReceiverRequiresExactRouteNoTokensAndImmutablePrice() external {
        Inbound memory m = Inbound(
            bytes32(uint256(1)),
            3478487238524512106,
            abi.encode(address(source)),
            abi.encode(uint64(1500), P + 3, uint128(49_003e6)),
            new TokenAmount[](0)
        );
        require(
            remote.supportsInterface(0x01ffc9a7)
                && remote.supportsInterface(
                    bytes4(keccak256("ccipReceive((bytes32,uint64,bytes,bytes,(address,uint256)[]))"))
                )
        );
        require(!remote.supportsInterface(0xffffffff));
        vm.expectRevert();
        remote.ccipReceive(m);
        m.sourceChainSelector = 1;
        reject(m);
        m.sourceChainSelector = 3478487238524512106;
        m.sender = abi.encode(address(this));
        reject(m);
        m.sender = abi.encode(address(source));
        m.destTokenAmounts = new TokenAmount[](1);
        reject(m);
        m.destTokenAmounts = new TokenAmount[](0);
        vm.prank(address(transport));
        remote.ccipReceive(m);
        m.data = abi.encode(uint64(1500), P + 3, uint128(55_555e6));
        reject(m);
        m.data = abi.encode(uint64(2100), P + 3, uint128(55_555e6));
        reject(m);
        require(remote.priceAt(1500, P + 3) == 49_003e6);
    }

    function reject(Inbound memory m) private {
        vm.expectRevert();
        vm.prank(address(transport));
        remote.ccipReceive(m);
    }

    function testCannotInstallOnAnotherChain() external {
        vm.chainId(1);
        vm.expectRevert();
        new ChainlinkFixing(IRounds(address(feed)), address(transport));
        vm.expectRevert();
        new CCIPFixing(address(transport), address(source));
    }
}
