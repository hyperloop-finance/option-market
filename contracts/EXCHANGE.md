# European option book · V2

The [Chainlink release](CHAINLINK.md) uses the same clearing and order interfaces with new, independently funded books. The deterministic prices and round 1 below apply only to the original scenario deployment.

This testnet release adds a separate order book and clearing system alongside the [original put market](README.md). Both use single-sided Uniswap v3 principal. The put implements Term Liquidity Options. The covered call is an extension with its own BTC reserve. V1 quotes, approvals and claims stay in V1. There is no migration or shared collateral.

**Only use freely mintable test tokens.** The example price and future fixings are public functions of time. Their purpose is to make settlement reproducible. No independent audit or production oracle validation has been performed.

## Units and settlement

A series is identified by maturity in UTC seconds, strike in six-decimal USDC atoms per BTC, and a call flag. Expiries have minute precision and may be at most 730 days away at submission. Orders expire no later than the series. Each lot is 0.001 BTC. The minimum tick for both strike and premium is 0.01 USDC per BTC. For quantity q BTC, strike K, premium p and fixing S, these are the transfers before rounding.

| Instrument | Buyer pays at fill | Principal withdrawn at issuance | Long payout at maturity | Writer receives at maturity |
| --- | --- | --- | --- | --- |
| Put | q p USDC | q K USDC | q max(K − S, 0) USDC | q min(K, S) USDC |
| Covered call | q p USDC | q BTC | q max(S − K, 0) / S BTC when S > 0, else zero | Remaining BTC |

The buyer pays the seller in USDC. Premium is separate from collateral. Each fill has exact premium and principal at the allowed tick and lot. A 0.010 BTC put at 80,000 withdraws 800 USDC. With a 75,000 fixing, the buyer receives 50 USDC and the writer receives 750 USDC. A 0.010 BTC call at 80,000 withdraws 1,000,000 satoshis. At 100,000 the buyer gets 200,000 and the writer gets 800,000 satoshis.

[OptionMath](src/exchange/OptionMath.sol) rounds the aggregate long pool up once to the smallest token unit. The short pool receives the exact residual. For either pool A and total lots N, a holder of n lots after m lots have been redeemed gets `floor(A (m+n) / N) − floor(A m / N)`. This partitions the entire pool, including when one side earns zero. An estimate can change by a single token atom with claim order. Receipts record the exact amount.

## Trading and custody

- [OptionBook](src/exchange/OptionBook.sol) accepts bids, written asks and resale asks. A resting bid deposits the remaining premium. A resale reserves existing longs. A writing order requires an approved NFT and leaves its principal in the pool until execution. Only one live writing order per NFT is supported.
- [V3Source](src/exchange/V3Source.sol) verifies the NFT, owner, manager, pair, pool, orientation, approval and liquidity. A reverting probe checks that one lot can be funded. On each issuance it reconciles principal removed, direct collection to the reserve, remaining liquidity and amounts owed. Existing fees and excess principal remain attributable to the NFT. The withdrawn portion stops earning LP fees. There is no automatic redeposit.
- An order specifies up to 16 makers. Fills occur in the supplied order at resting prices within the limit. A limit can post the remainder. Immediate-or-cancel needs a nonzero fill. Fill-or-kill needs the full size. A client can use a bounded sweep for a market order. There is no automatic central matcher or guaranteed best execution. Anyone can cross two compatible resting orders at the older price. Any improvement goes back to the bidder.
- Both counterparty restrictions are checked. Self trades are disallowed. Replacing an order checks its remaining lots and cancels and resubmits atomically. A maker can cancel at any time. After the deadline anyone can release escrow to its owner. Revoking approval or changing the LP can make a writing order unfillable. Cancel it explicitly to retire the quote.
- [ClearingHouse](src/exchange/ClearingHouse.sol) creates an [OptionReserve](src/exchange/OptionReserve.sol) at first issuance for each series. Resales transfer long lots without minting new exposure. Shorts stay fully funded through expiry. The book does not net long and short balances, lend reserves or allow early exercise.
- [TermSettlement](src/settlement/TermSettlement.sol) fixes one price per maturity for the V2 book. Anyone can settle and pay the entitled address. A wallet can settle both of its sides across up to 16 series with `claimAll`. Already paid legs are skipped. An invalid observation reverts the batch. Individual settlement remains available.
- [OptionLens](src/exchange/OptionLens.sol) exposes series and account information. Use the same block for all pages of a snapshot. Bids are held by the book, separately from long and short entitlements. Indexes are one-based.

## Scope and assumptions

The book depends on a canonical manager and pool, ordinary exact-transfer ERC-20s (8 and 6 decimals), and an immutable fixing source with timely observations. A missing fixing can lock the reserve. Pool movement or an intervening transaction can invalidate a quote before execution. There are no admin recovery transfers, upgrades, liquidation engine, portfolio margin, or claim to production readiness. Do not send funds directly to these contracts.

[TestnetIndex](src/testnet/TestnetIndex.sol) uses round 1 and repeats a 76,000 to 84,000 to 76,000 triangle every six hours. Every 08:00 UTC seed expires at the same simulated price of 81,333.333333. [ScenarioMaker](src/testnet/ScenarioMaker.sol) can place and cancel its own quotes with faucet tokens. The initial three maturities have nine strikes on each wing and extra depth at 80,000. Quotes are finite, static and can expire or be consumed. Trades and balances come from chain state.

## Reproduction

Run from `contracts/` with the toolchain in the [repository guide](../README.md).

```sh
forge fmt --check
forge fmt --check integration
forge test -vv
bash script/abi.sh --check
python3 integration/uniswap.py
FOUNDRY_FUZZ_RUNS=15000 FOUNDRY_INVARIANT_RUNS=768 FOUNDRY_INVARIANT_DEPTH=128 forge test --match-path 'test/exchange/*'
```

The integration suite uses upstream v3 bytecode in both token orderings. For a local preview on a fork, run `python3 -B integration/exchange_fork.py --preview --chain 421614` or use 46630. Omit `--preview` to exercise a recorded release with active seeded quotes. These checks send transactions only to the disposable local Anvil process.

The release operator builds a clean checkout matching remote main, then runs `python3 -B script/exchange.py --broadcast CHAIN_ID` with the encrypted test keystore and password file configured outside Git. It verifies the existing V1 dependencies and writes a per-chain transaction journal in `.local/`. Reconcile any pending receipt before retrying in the same checkout. Publish only the resulting non-secret manifest at `deployments/v2/CHAIN_ID.json`. Preserve the deployed source SHA even after publishing the manifest.
