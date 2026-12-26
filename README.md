# Hyperloop Option Market

**BTC / USDC European options funded by single-sided Uniswap v3 positions. Test assets only.**

[Read the research paper (PDF)](whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Awakening contracts](https://github.com/hyperloop-finance/awakening-contracts) · [Hyperloop Finance](https://www.hyperloop-fi.xyz/)

## European option book · V2

The [exchange guide](contracts/EXCHANGE.md) describes the two-sided book, partial fills, escrow, transferable long exposure and expiry claims. A TLO put removes strike × size in USDC from the LP at issuance. A covered call removes the full underlying quantity in BTC. Premium is always paid in USDC. Each series has its own reserve. The simulated index and future fixings are public. V1 remains separate and callable.

The [deployed source](https://github.com/hyperloop-finance/option-market-contract/commit/c381cf1c12e4eda378bbcd979ae90913be6ed4b9) is `c381cf1`. Select a network below after [starting the app](#local-and-testnet-apps).

| Network | V2 option book | Release record |
| --- | --- | --- |
| [Arbitrum Sepolia · 421614](http://127.0.0.1:3189/?chainId=421614) | [0xcfa29ba47b5bd7e1e808868bb46f33b49e77bf58](https://sepolia.arbiscan.io/address/0xcfa29ba47b5bd7e1e808868bb46f33b49e77bf58) | [Contracts and transactions](deployments/v2/421614.json) |
| [Robinhood Testnet · 46630](http://127.0.0.1:3189/?chainId=46630) | [0x1112e1e7a4d95392421704530e60d113e5b9833e](https://explorer.testnet.chain.robinhood.com/address/0x1112e1e7a4d95392421704530e60d113e5b9833e) | [Contracts and transactions](deployments/v2/46630.json) |

Each market opened with 132 orders across 54 contracts. The first three expiries are 27 December 2026, 2 January 2027 and 23 January 2027 at 08:00 UTC. Quotes can fill or expire. The simulated BTC index moves between 76,000 and 84,000 over a six-hour cycle. Each of these expiries fixes at **81,333.333333 tUSDC per BTC**. There is no live BTC price feed in this release. The contracts have not been independently audited.

## Contracts

The public [Foundry project](contracts/) lives alongside the whitepaper. See the [contract guide](contracts/README.md) for settlement rules, assumptions and risks. To run the contract checks with Foundry 1.7.1, Python 3 and npm, start at the repository root.

```sh
cd contracts
forge fmt --check
forge test -vv
python3 integration/uniswap.py
```

## Original put market · V1 · 2026-12-21

Contracts were built from [fb14e62](https://github.com/hyperloop-finance/option-market-contract/commit/fb14e6209b489693771dc211209d01bb6dbee041). Markets use separate v3 deployments and the same permissionless test assets as Awakening. Funds have no monetary value. The deterministic expiry price is **50,000 tUSDC per BTC** for every maturity.

| Chain | Market | Release record |
| --- | --- | --- |
| Arbitrum Sepolia · 421614 | [0x392c591b618e3a4b8094bb724b210e0f3e2fcd99](https://sepolia.arbiscan.io/address/0x392c591b618e3a4b8094bb724b210e0f3e2fcd99) | [Addresses and transactions](deployments/421614.json) |
| Robinhood Testnet · 46630 | [0x76280752b9e2ffc2a043bce0dbc97fe813135554](https://explorer.testnet.chain.robinhood.com/address/0x76280752b9e2ffc2a043bce0dbc97fe813135554) | [Addresses and transactions](deployments/46630.json) |

Use [Legacy puts](http://127.0.0.1:3189/legacy) for the original offers and claims. V1 and V2 approvals and balances are separate. Both V1 markets launched with one 0.01 BTC put at an 80,000 strike, a 30 tUSDC premium, a seven-day offer window and a 30-day maturity. Anyone may fill an open offer once.

### Original implementation

This release implements the Uniswap v3 design in the paper. It includes writer-authorized listings, atomic liquidity withdrawal and premium transfer, a dedicated vault per fill, fixed-maturity settlement and separate buyer and writer claims. Each offer fills once in full. The market accepts single-sided quote principal. Moving capital out of a position ends its participation in the pool until the owner independently redeposits it.

The market deploys a shared settlement contract and creates an immutable vault for each fill. All strikes at a given maturity share the recorded price. Public listings remain available in the app. The [contract API](contracts/src/interfaces/ITermMarket.sol) also accepts a private signed quote from a writer. The [loan coverage lens](contracts/src/periphery/LoanCoverageLens.sol) checks matching terms but does not assign a put to a loan.

## Local and testnet apps

| Local directory | Repository | Verified revision |
| --- | --- | --- |
| [`contracts/`](contracts/) | Public · this repository | [Same revision as this checkout](contracts/README.md) |
| `backend/` | Private | [`e6109f31563c0a21d7382acdb7e962d5552d3231`](https://github.com/hyperloop-finance/option-market-backend/commit/e6109f31563c0a21d7382acdb7e962d5552d3231) |
| `frontend/` | Private | [`931d3b3b1db58fcd2e2d5df17eb71ea5fd98f935`](https://github.com/hyperloop-finance/option-market-frontend/commit/931d3b3b1db58fcd2e2d5df17eb71ea5fd98f935) |

The frontend and backend are independent private checkouts. This repository includes the contracts and research. Access to both private repositories is required for the full app. From a fresh clone of this repository with Foundry 1.7.1, Java 21, Node 22+, pnpm 9.14.4, npm, curl and Python 3 installed, run the following commands.

```sh
git clone https://github.com/hyperloop-finance/option-market-backend.git backend
git -C backend checkout --detach e6109f31563c0a21d7382acdb7e962d5552d3231
git clone https://github.com/hyperloop-finance/option-market-frontend.git frontend
git -C frontend checkout --detach 931d3b3b1db58fcd2e2d5df17eb71ea5fd98f935
./backend/ops/local.sh
```

If both private revisions are already present, run only the last command. Open [the local desk](http://127.0.0.1:3187). No browser wallet is required. Select an ask to buy, review the premium and confirm. Open Positions to sell a long into a bid. Use Liquidity to mint a single-sided NFT and write against its principal. Builder models up to eight contracts at one expiry. Each order requires its own review and execution.

The local script runs upstream v3 factory, pool and NFT manager bytecode on a disposable Anvil chain. Ctrl+C discards that chain. The [local V1 settlement example](http://127.0.0.1:3187/legacy) uses a 50,000 fixing. The V1 direct-feed adapter can leave reserves locked if suitable rounds are unavailable.

For the public testnets, run `./backend/ops/testnets.sh` in a separate terminal. Open [the testnet desk](http://127.0.0.1:3189). A browser wallet and test ETH on the selected chain are required to transact. Faucet mints 1,000 tUSDC, tBTC or tUSDT per request. Use tUSDC to pay premium or fund a put and tBTC to fund a call. tUSDT is for faucet testing only.

## Where demand comes from

- **Awakening loans** need a put matched to the collateral, loan amount and maturity.
- **On-chain collar loans** would add a call that the borrower sells to offset part of the put premium.
- **Spot and perpetual positions** could use the same market to buy puts or calls tailored to the size and duration of a hedge.

## Where liquidity could come from

Our first proposal, **Term Liquidity Options (TLO)**, lets Uniswap v3 liquidity providers commit capital to write fixed-maturity puts. The linked research paper covers this design. Other sources are exploratory.

| Potential participants | Research question |
| --- | --- |
| Uniswap v3 LPs | How can a provider move part of a position into a dedicated put reserve and earn a premium? |
| Aave suppliers | How much supplied capital could a participant withdraw and commit after accounting for outstanding debt and available liquidity? |
| Hyperliquid liquidity providers | When could a vault participant withdraw capital for option reserves, given lockups and changes in vault equity? |

Each participant would opt in. Only assets transferred into a dedicated reserve would count toward its coverage. The V2 testnets support Uniswap v3. Lending and perpetual sources remain research topics.

## How Uniswap LP capital supplies protection

1. **Commit LP capital.** A liquidity provider authorizes a designated portion of an eligible Uniswap v3 position to be withdrawn using existing Uniswap interfaces, without modifying Uniswap contracts.
2. **Lock the protection reserve.** The withdrawn quote assets enter a segregated reserve sized to cover the put's maximum payout. The committed capital leaves active market making and cannot be withdrawn or reused during the protection term.
3. **Earn an upfront premium.** The LP becomes the put writer, receives the premium and accepts the downside risk. The protection buyer receives a fixed-maturity put claim.
4. **Settle onchain.** At maturity, the reserve pays the buyer according to the agreed settlement price, and the LP receives the residual reserve.

The construction reuses **existing LP capital and provider relationships**. The proposed payout contract and dedicated reserve convert the committed assets into fixed-maturity protection. The same capital is not simultaneously active Uniswap liquidity and fully available option collateral.

## Planned lending integration

- Match each put's underlying asset, notional, strike and maturity to the loan's protection requirements.
- Attribute option coverage to loans through Hyperloop Awakening's Put Attribution Token (PAT) layer.
- Make reserve coverage and protection terms verifiable before loan origination.
- Integrate option redemption with loan settlement.
- Complement external option venues with puts written by participating liquidity providers.

Full reserve coverage removes the need for the writer to top up margin or be liquidated to fund the specified payoff. Payment still depends on correct contracts, valid settlement prices, available reserve tokens and a functioning underlying chain. This is not an unconditional zero-loss guarantee or a claim of lower premiums or higher capital efficiency.

## Related work

- [Awakening whitepaper](https://github.com/hyperloop-finance/awakening-whitepaper) covers the loan payoff and the assumptions behind option attribution.
- [Uniswap v3 documentation](https://docs.uniswap.org/contracts/v3/overview) describes the liquidity positions this proposal would use.
