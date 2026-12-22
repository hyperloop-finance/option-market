# Hyperloop Term Liquidity Options

Local research implementation of fully funded, fixed-maturity BTC puts sourced from quote-only Uniswap v3 positions. [Research and release map](https://github.com/hyperloop-finance/option-market). No public deployment, audit or production approval. Never use real assets with the fixtures.

## Verification

Use Foundry 1.7.1, Solidity 0.8.28, Python 3 and npm.

```sh
forge fmt --check
forge test -vv
python3 integration/uniswap.py
```

The integration runner fetches npm release archives for v3-core 1.0.1 and v3-periphery 1.4.4, verifies SHA-256 and reads the factory and NFT manager artifacts into the ignored cache. It deploys the upstream bytecode locally, initializes a pool, mints an NFT, leaves a previous withdrawal uncollected, fills a put and checks residual liquidity, prior claims and reserve balances in both token orders. No fork endpoint is required.

## Protocol

* A market fixes one trusted v3 position manager, an 8-decimal underlying, a 6-decimal standard quote token and a fixing adapter at construction. No upgrade, sweep, margin or administrator path exists.
* The writer approves one NFT and signs an on-chain `list` transaction binding raw liquidity, quantity, strike, total premium, expiry, acceptance deadline and optional buyer. One pending offer per NFT. Cancellation leaves the NFT approval in place. Revoke it separately when finished. Cancel before transferring the NFT. Offers may become fillable again after ownership, tick or approval changes.
* `fill` checks the writer, approval, deadline, recipient and quote-only pool range again. It burns the specified liquidity, requires sufficient new quote principal and zero base, collects exactly the reserve and verifies the balance delta. Prior amounts owed, fees and excess proceeds remain with the NFT. The buyer pays the premium directly to the writer in the same transaction. A failure rolls everything back. Listings can be unfillable until this check succeeds.
* `finalize` records the maturity price and payoff once. `claim` can be called by anyone for either side in any order. Only the original buyer and writer can receive their respective proceeds. Both flags must be processed, including zero amounts. Orders share one token balance with separate liabilities. There is no restoration of LP liquidity.
* With q in base atoms and K and S in quote atoms per BTC, reserve = ceil(q K / 1e8), payout = ceil(q max(K − S, 0) / 1e8), writer residual = reserve − payout. The premium is separate. For 1 BTC at 80,000 and a fixing of 50,000 the reserve splits into 30,000 and 50,000 USDC.

## Assumptions and limitations

`RoundFixing` requires a direct underlying/quote feed with sequential, time-ordered completed rounds. Supply the first round at or after expiry. The preceding observation must be strictly earlier. Both must be within the configured window. Prices truncate to six decimals. Phase transitions, gaps, stale or nonpositive answers can leave funds locked indefinitely. No fallback, USD conversion or discretionary settlement is included. Local `ScenarioFixing` always uses 50,000 for round 1.

The pool tick is an eligibility check only. It never sets the payout. The market assumes a canonical manager and standard tokens with no transfer taxes, rebases or issuer interventions. Treat price manipulation, chain liveness, oracle availability, asset freezes and contract bugs as unresolved deployment risks. External audit, chain-specific dependency verification, outage handling and economic review remain open. No loan escrow or transferable option token is included.
