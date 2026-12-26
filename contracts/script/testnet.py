"""Release a single, isolated demonstration market. Run from contracts/."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import time

NETWORKS = {421614: "https://sepolia-rollup.arbitrum.io/rpc",
            46630: "https://rpc.testnet.chain.robinhood.com"}
BASE = "0xc1790b5495549bff3e4cce51970668ba6061666a"
CASH = "0xa3d01377cd4f3de0ae5fa51b06aba09bfd2c463c"
USDT = "0x16efe1e261576fa05268c8fff74985df50d8f868"
ZERO = "0x" + "00"*20
SIGNER = "0x3b6052002ab7f2513225f215b0cd42ca08c6a139"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def rpc(method, *params):
    payload = json.dumps(dict(jsonrpc="2.0", id=1, method=method, params=params))
    # Read calls may retry. Broadcast is always reconciled using the saved hash.
    retry = ["--retry", "0"] if method == "eth_sendRawTransaction" else ["--retry", "2", "--retry-all-errors"]
    result = json.loads(run("curl", "--http1.1", "-fsS", "--max-time", "25", *retry,
                            "-H", "Content-Type: application/json", "--data", payload, url))
    require("result" in result, method + ": " + str(result.get("error"))[:250])
    return result["result"]


def calldata(sig, *args):
    return run("cast", "calldata", sig, *map(str, args))


def read(target, sig, *args):
    return rpc("eth_call", dict(to=target, data=calldata(sig, *args)), "latest")


def digest(address):
    code = rpc("eth_getCode", address, "latest")
    require(len(code) > 2, "No runtime")
    return hashlib.sha256(bytes.fromhex(code[2:])).hexdigest()


def send(label, to, data, value=0):
    require(0 <= value <= 500_000_000_000_000 and (not value or to), "Native test fee cap exceeded")
    if label not in hashes:
        tx = dict(data=data, **{"from": SIGNER})
        if value:
            tx["value"] = hex(value)
        if to:
            tx["to"] = to
        limit = int(rpc("eth_estimateGas", tx), 16) * 13 // 10 + 50000
        price = int(rpc("eth_gasPrice"), 16) * 12 // 10
        require(price <= 100_000_000 and limit < 16_000_000, "Fee cap exceeded")
        require(int(rpc("eth_getBalance", SIGNER, "latest"), 16) >= limit*price + value, "Need test ETH")
        nonce = rpc("eth_getTransactionCount", SIGNER, "pending")
        target = [to, data] if to else ["--create", data]
        raw = run("cast", "mktx", "--rpc-url", url, "--chain", str(chain), "--legacy",
                  "--nonce", str(int(nonce, 16)), "--gas-limit", str(limit),
                  "--gas-price", str(price), "--value", str(value), *wallet, *target)
        hashes[label] = run("cast", "keccak", raw)
        tmp = state.with_suffix(".tmp")
        tmp.write_text(json.dumps(hashes))
        tmp.replace(state)
        print(label, hashes[label], flush=True)
        try:
            require(rpc("eth_sendRawTransaction", raw) == hashes[label], "Transaction hash mismatch")
        except Exception:
            if not rpc("eth_getTransactionByHash", hashes[label]):
                raise RuntimeError("Reconcile journalled transaction before resuming: "+hashes[label]) from None
    for _ in range(60):
        receipt = rpc("eth_getTransactionReceipt", hashes[label])
        if receipt:
            require(receipt["status"] == "0x1", "Reverted: " + label)
            return receipt
        time.sleep(2)
    raise RuntimeError("Check pending transaction " + hashes[label])


def create(name, *args):
    path = (Path("cache/upstream") / (name + ".json") if name in
            ("UniswapV3Factory", "NonfungiblePositionManager") else
            Path("out") / (name + ".sol") / (name + ".json"))
    data = json.loads(path.read_text())["bytecode"]["object"]
    return send(name, None, data + "".join(a[2:].zfill(64) for a in args))["contractAddress"]


def deploy():
    require(int(rpc("eth_chainId"), 16) == chain, "Wrong chain")
    require(run("cast", "wallet", "address", *wallet).lower() == SIGNER, "Wrong test operator")
    tokens = []
    for address, symbol, decimals in [(CASH, "tUSDC", 6), (BASE, "tBTC", 8), (USDT, "tUSDT", 6)]:
        code_hash = digest(address)
        require(code_hash == ("edf1d4b6e4153814d59395af45f4be27bb16c77f1f7bb030598813c1b76c2d74"
                if decimals == 8 else "d0311a31f6926ec26c920648cd592e059e4b2fcd199ce4e95805bd16fe32c3e5"),
                "Unexpected test asset")
        require(bytes.fromhex(read(address, "symbol()")[130:]).rstrip(b"\0").decode() == symbol
                and int(read(address, "decimals()"), 16) == decimals, "Wrong token metadata")
        tokens.append(dict(address=address, symbol=symbol, decimals=decimals, runtimeSha256=code_hash))
    factory = create("UniswapV3Factory")
    manager = create("NonfungiblePositionManager", factory, ZERO, ZERO)
    # tUSDC is token0. At 80k the pool tick lies below the entire LP range.
    sqrt = math.isqrt((1 << 192) // 800)
    send("initialize", manager, calldata("createAndInitializePoolIfNecessary(address,address,uint24,uint160)",
                                         CASH, BASE, 3000, sqrt))
    pool = "0x" + read(factory, "getPool(address,address,uint24)", CASH, BASE, 3000)[-40:]
    require(pool != ZERO, "Missing pool")
    oracle = create("TestnetFixing")
    market = create("TermMarket", manager, BASE, CASH, oracle)
    send("claim", CASH, calldata("faucet()"))
    send("depositApproval", CASH, calldata("approve(address,uint256)", manager, 900_000_000))
    mint = send("mint", manager, calldata(
        "mint((address,address,uint24,int24,int24,uint256,uint256,uint256,uint256,address,uint256))",
        f"({CASH},{BASE},3000,-66600,-66000,900000000,0,899999999,0,{SIGNER},{2**256-1})"))
    token_id, = [int(log["topics"][3], 16) for log in mint["logs"]
                 if log["address"].lower() == manager.lower() and len(log["topics"]) == 4
                 and log["topics"][0] == run("cast", "keccak", "Transfer(address,address,uint256)")]
    info = read(market, "inspect(uint256)", token_id)[2:]
    require("0x"+info[24:64] == SIGNER and int(info[128:192], 16) == 1, "LP not eligible")
    send("writerApproval", manager, calldata("approve(address,uint256)", market, token_id))
    now = int(rpc("eth_getBlockByNumber", "latest", False)["timestamp"], 16)
    offer = send("list", market, calldata("list(uint256,uint128,uint128,uint128,uint128,uint64,uint64,address)",
                 token_id, int(info[64:128], 16), 1_000_000, 80_000_000_000, 30_000_000,
                 now+30*86400, now+7*86400, ZERO))
    order = int(read(market, "listingOf(uint256)", token_id), 16)
    require(order > 0, "Missing offer")
    manifest = dict(chainId=chain, market=market, underlying=BASE, quote=CASH, manager=manager,
                    oracle=oracle, runtimeSha256=digest(market), sandbox=False, faucet=tokens,
                    fixing="50000000000", settlement="0x"+read(market, "settlement()")[-40:],
                    factory=factory, pool=pool, sourceCommit=sha, transactions=hashes,
                    seedOrder=order, block=int(offer["blockNumber"], 16))
    output = state.parent / f"{chain}.json"
    output.write_text(json.dumps(manifest, indent=2) + "\n")
    print(output, market, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--broadcast", type=int, choices=NETWORKS, required=True)
    chain = parser.parse_args().broadcast
    url = NETWORKS[chain]
    sha = run("git", "rev-parse", "HEAD")
    require(not run("git", "status", "--porcelain") and
            sha == run("git", "ls-remote", "origin", "refs/heads/main").split()[0], "Use clean pushed main")
    wallet = ["--keystore", os.environ["TESTNET_KEYSTORE"], "--password-file", os.environ["TESTNET_PASSWORD_FILE"]]
    state = Path(".local") / f"{chain}-{sha}.json"
    state.parent.mkdir(exist_ok=True)
    hashes = json.loads(state.read_text()) if state.exists() else {}
    deploy()
