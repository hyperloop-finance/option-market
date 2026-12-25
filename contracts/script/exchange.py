"""V2 release and repeatable demo quotes. Run from contracts/ on a clean built checkout.

--local is restricted to loopback Anvil. --broadcast uses the pinned V1 token/pool
records and the encrypted test operator. Neither mode uses real assets.
"""
import argparse
import json
import math
import os
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
import testnet as tx


def address(target, sig):
    data = tx.read(target, sig)
    tx.require(len(data) == 66 and int(data, 16) > 0, "Bad address " + sig)
    return "0x" + data[-40:]


def local_send(label, target, data):
    # No unlocked-RPC signing is used on any public network.
    args = [target, data] if target else ["--create", data]
    receipt = json.loads(tx.run("cast", "send", "--rpc-url", tx.url, "--unlocked",
                                "--from", operator, "--gas-limit", "25000000", "--timeout", "480",
                                "--rpc-timeout", "480", "--json", *args))
    tx.require(receipt["status"] == "0x1", "Local transaction failed: " + label)
    tx.hashes[label] = receipt["transactionHash"]
    return receipt


def create(name, *args):
    location = "Fixtures" if name == "TestCoin" else name
    path = Path("out", location + ".sol", name + ".json")
    data = json.loads(path.read_text())["bytecode"]["object"]
    payload = data + "".join(arg[2:].zfill(64) for arg in args)
    return send(name, None, payload)["contractAddress"].lower()


def level(strike, call, days, depth):
    # Illustrative quoting convention. Resting premium per BTC, six decimals.
    # Settlement follows the public scenario, not this zero-rate valuation.
    t = days / 365
    vol = 0.62 + abs(strike - 80_000) / 100_000
    d1 = math.log(80_000 / strike) / (vol * math.sqrt(t)) + 0.5 * vol * math.sqrt(t)
    d2 = d1 - vol * math.sqrt(t)
    nd = lambda d: 0.5 * math.erfc(-d / math.sqrt(2))
    c = 80_000 * nd(d1) - strike * nd(d2)
    mid = max(8, c if call else c + strike - 80_000)
    half = max(2, round(mid * 0.025)) * (depth + 1)
    bid, ask = max(1, round(mid - half)), round(mid + half)
    size = (8 + depth * 4) if strike == 80_000 else 5 + strike // 2000 % 4
    return f"({strike * 10**6},{str(call).lower()},{bid * 10**6},{ask * 10**6},{size})"


def seed(maker, start, preview=False):
    # Three expiries at 08:00 UTC. Each side at the center strike has three levels.
    anchor = (start - 8 * 3600) // 86400 * 86400 + 8 * 3600
    expiries = []
    for days in ([8] if preview else [2, 8, 29]):
        expiry = anchor + days * 86400
        expiries.append(expiry)
        strikes = [68000,72000,76000,78000,80000,82000,84000,88000,92000]
        levels = [level(k, call, (expiry - start) / 86400, 0) for k in strikes for call in [True, False]]
        levels += [level(80000, call, (expiry - start) / 86400, depth)
                   for depth in (1, 2) for call in [True, False]]
        if preview:
            levels = levels[8:10]  # One bid/ask on each wing to exercise the external V3 pool.
        for i in range(0, len(levels), 8):
            data = tx.calldata("seed(uint64,(uint64,bool,uint64,uint64,uint32)[])", expiry,
                               "[" + ",".join(levels[i:i+8]) + "]")
            send(f"quotes-{expiry}-{i}", maker, data)
    return expiries


def launch(legacy):
    btc, cash, manager = [legacy[k].lower() for k in ("underlying", "quote", "manager")]
    tx.require(int(tx.rpc("eth_chainId"), 16) == chain == legacy["chainId"], "Wrong network")
    tx.require(tx.digest(legacy["market"]) == legacy["runtimeSha256"], "Unexpected legacy market")
    for sig, expected in [("manager()", manager), ("underlying()", btc), ("quote()", cash)]:
        tx.require(address(legacy["market"], sig) == expected, "Source mismatch: " + sig)
    if local:
        usdt = create("TestCoin", "0x06")
        tokens = [dict(symbol=s, address=a, decimals=d, runtimeSha256=tx.digest(a))
                  for s, a, d in [("tUSDC",cash,6), ("tBTC",btc,8), ("tUSDT",usdt,6)]]
    else:
        tokens = legacy["faucet"]
        tx.require([t["address"] for t in tokens] == [tx.CASH,tx.BASE,tx.USDT], "Token list")
        for t in tokens:
            tx.require(tx.digest(t["address"]) == t["runtimeSha256"], "Token code")
    oracle = create("TestnetIndex")
    book = create("OptionBook", manager, btc, cash, oracle)
    clearing = address(book, "clearing()")
    settlement = address(clearing, "settlement()")
    lens = create("OptionLens", book)
    maker = create("ScenarioMaker", book)
    for contract, getter, expected in [(lens,"book()",book), (maker,"book()",book),
            (clearing,"book()",book), (book,"manager()",manager), (book,"underlying()",btc),
            (book,"quote()",cash), (book,"oracle()",oracle), (settlement,"oracle()",oracle)]:
        tx.require(address(contract,getter) == expected, "Deployment dependency mismatch")
    entries = dict(book=book, lens=lens, clearing=clearing, settlement=settlement, maker=maker,
                   oracle=oracle, underlying=btc, quote=cash, manager=manager)
    runtime = {k:tx.digest(a) for k,a in entries.items()}
    created = tx.rpc("eth_getTransactionReceipt",tx.hashes["OptionBook"])
    height = int(created["blockNumber"],16)
    start = int(tx.rpc("eth_getBlockByNumber",hex(height),False)["timestamp"],16)
    expiries = seed(maker,start,args.preview_pair)
    count = int(tx.read(book,"orderCount()"),16)
    order_target, series_target = (4, 2) if args.preview_pair else (132, 54)
    tx.require(count >= order_target and int(tx.read(book,"seriesCount()"),16) >= series_target, "Missing levels")
    manifest = dict(version=2, chainId=chain, sandbox=local, **entries, runtime=runtime, faucet=tokens,
                    sourceCommit=sha, block=height, transactions=tx.hashes, seedExpiries=expiries)
    output.write_text(json.dumps(manifest, indent=2)+"\n")
    print(chain, book, "orders", count, "manifest", output, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--local", type=Path, help="Path to legacy Anvil deployment.json")
    group.add_argument("--broadcast", type=int, choices=tx.NETWORKS)
    parser.add_argument("--preview-pair", action="store_true", help="Local fork test using one strike only")
    args = parser.parse_args()
    if args.preview_pair and not args.local:
        parser.error("A release must include the full seed")
    local = args.local is not None
    tx.hashes = {}
    if local:
        chain = 31337
        sha = "local"
        tx.url = os.environ.get("MARKET_RPC", "http://127.0.0.1:18545")
        tx.require(re.fullmatch(r"http://127\.0\.0\.1:[0-9]{2,5}", tx.url), "Loopback only")
        tx.require("anvil" in tx.rpc("web3_clientVersion").lower(), "Expected Anvil")
        operator = tx.rpc("eth_accounts")[0]
        send = local_send
        path = args.local
        output = path.with_name("exchange.json")
    else:
        tx.chain = chain = args.broadcast
        tx.url = tx.NETWORKS[chain]
        tx.sha = sha = tx.run("git","rev-parse","HEAD")
        tx.require(not tx.run("git","status","--porcelain") and
                   sha == tx.run("git","ls-remote","origin","refs/heads/main").split()[0], "Use clean pushed main")
        tx.wallet = ["--keystore",os.environ["TESTNET_KEYSTORE"],"--password-file",os.environ["TESTNET_PASSWORD_FILE"]]
        tx.require(tx.run("cast","wallet","address",*tx.wallet).lower()==tx.SIGNER, "Wrong operator")
        tx.state = Path(".local") / f"exchange-{chain}-{sha}.json"
        tx.state.parent.mkdir(exist_ok=True)
        tx.hashes = json.loads(tx.state.read_text()) if tx.state.exists() else {}
        path = Path(f"../deployments/{chain}.json")
        output = tx.state.parent / f"exchange-{chain}.json"
        send = tx.send
    launch(json.loads(path.read_text()))
