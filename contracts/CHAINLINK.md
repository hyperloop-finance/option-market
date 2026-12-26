# BTC / USD testnet settlement

This is a separate release of the European OptionBook. Previous books keep their original oracles, approvals, orders and claim rights. The test assets have no monetary value. A test USDC is defined as one USD for the contract. There is no USDC redemption or stablecoin depeg adjustment.

## Sources and trust boundaries

* Arbitrum Sepolia (421614) uses the [Chainlink BTC / USD proxy](https://arbitrum-sepolia.blockscout.com/address/0x56a43eb56da12c0dc1d972acb089c06a5def8e69) from the [reference directory](https://reference-data-directory.vercel.app/feeds-ethereum-testnet-sepolia-arbitrum-1.json). The eight-decimal answer is divided by 100, rounding down to six decimals.
* Robinhood Chain Testnet (46630) uses the same observation delivered over [Chainlink CCIP from Arbitrum Sepolia](https://docs.chain.link/ccip/directory/testnet/chain/ethereum-testnet-sepolia-arbitrum-1) to the [Robinhood router](https://docs.chain.link/ccip/directory/testnet/chain/robinhood-testnet). The BTC/USD index displayed before expiry comes directly from Arbitrum. A displayed index cannot settle a Robinhood series.
* [ChainlinkFixing](src/settlement/ChainlinkFixing.sol) reads the immutable proxy. For expiry T, the required round r satisfies updatedAt(r−1) < T ≤ updatedAt(r). Both adjacent rounds must be positive, complete, in the same proxy phase, and each no more than one hour from T. [RoundFixing](src/RoundFixing.sol) independently checks the hint in the settlement or relay transaction. The latest answer is only a reference. The search helper locates historical rounds within the active phase. An earlier valid phase can be supplied directly if needed.
* The source constructs the message exclusively from the expiry and the verified on-chain round. The receiver authenticates the router, the source chain selector and the exact publishing contract. No tokens are accepted. An identical delivery is idempotent. A different result for an already recorded expiry is rejected. Any user can send the report by paying the source network's native test fee. One report serves every strike and both wings at that expiry.
* A delayed observation or message leaves claims pending. An unavailable round, a phase boundary, an extended outage, or loss of the messaging route can indefinitely prevent payment. There is no manual price, latest-price override, simulated substitute, or operator withdrawal. This test configuration has no production SLA or sequencer uptime guard.

## Release and verification

Run from a clean checkout of pushed main under `contracts/` with the encrypted test operator files supplied separately. The release checks both chain IDs, the previous token and manager links, the Chainlink description and decimals, the route, bytecode and immutable references. Starting a fresh release creates new contracts.

```sh
forge test -vv
python3 -B script/test_chainlink.py
python3 -B integration/uniswap.py
forge build
bash script/abi.sh --check
python3 -B script/exchange.py --chainlink --broadcast 421614
python3 -B script/exchange.py --chainlink --broadcast 46630
python3 -B script/oracle.py --release --exercise
```

The last command opens one short-lived test lot per wing on each chain with faucet assets. It verifies the adjacent feed rounds, settles Arbitrum, sends the observation through CCIP and checks the actual payouts and outstanding balances on both chains. Preserve the ignored `.local` receipt journal. Reconcile pending transactions before resuming from the same checkout. Publish the two non-secret manifests under `deployments/chainlink/` with the exact deployed source SHA.

## Published books

The [Arbitrum](../deployments/chainlink/421614.json) and [Robinhood](../deployments/chainlink/46630.json) books both use Solidity revision [b17b32b](https://github.com/hyperloop-finance/option-market-contract/commit/b17b32be7b41f8aa2cf2f9ad151071029d942efe). Foundry outputs both oracle artifacts under `out/ChainlinkFixing.sol/`. The release used a byte-identical copy of the generated receiver artifact at the path the original script expected. The current script reads it directly from Foundry's output directory. Read requests now retry transient RPC errors over HTTP/1.1. A raw transaction is never automatically resubmitted.

To recheck the [26 December settlement](../deployments/chainlink/verification.json) without a signer, run `python3 -B script/oracle.py --expiry 1798291560` from `contracts/`. This checks contract links, the adjacent BTC/USD rounds and delivery. In the receipt record, `btcUsd8` uses eight decimals. Prices ending in `6` use six decimals. The claim amounts are in the smallest token unit, with eight decimals for tBTC and six for tUSDC.

## Later expiries

For any matured expiry on the published books, pass its UTC Unix time in seconds.

```sh
python3 -B script/oracle.py --expiry "$EXPIRY"
python3 -B script/oracle.py --expiry "$EXPIRY" --relay
```

The first command only verifies. The second sends a missing observation with capped test ETH using the configured operator. A wallet may instead call `relayFee(receiver,expiry,round)` then `relay(receiver,expiry,round)` on the Arbitrum source. Excess fee is refunded. Check the CCIP message ID before retrying. A retry is possible after one hour. Once delivered, use the receiver's `report(expiry)` round with `finalize`, `settleAndClaim` or `claimAll` on Robinhood. No background signer is required.
