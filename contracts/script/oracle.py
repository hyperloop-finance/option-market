"""Both testnets, no real assets. Inspect by default. Broadcast only on an explicit flag.

--release uses the two local, newly deployed manifests before publication.
--exercise opens and settles one test lot per wing on both books. Resume from the same
clean checkout to reconcile the receipts. --relay publishes only an existing expiry.
"""
import argparse
import json
import os
from pathlib import Path
import sys
import time

sys.dont_write_bytecode = True
from exchange import FEED, ARBITRUM_ROUTER, ROBINHOOD_ROUTER, words, address, grid, relay_budget
import testnet as tx

ARB, RH = 421614, 46630
SUBMIT = "submit(((uint64,uint64,bool),uint8,uint64,uint32,uint64,uint256,uint128,address),uint256[],uint8)"
ROOT = Path(".local")


def manifest(chain):
    path = (
        ROOT / f"chainlink-{chain}.json" if args.release else Path(f"../deployments/chainlink/{chain}.json")
    )
    m = json.loads(path.read_text())
    tx.require(
        m["chainId"] == chain and not m["sandbox"] and m["pricing"]["feed"] == FEED, "Unexpected manifest"
    )
    return m


def select(chain):
    tx.chain = chain
    tx.url = tx.NETWORKS[chain]
    tx.require(int(tx.rpc("eth_chainId"), 16) == chain, "Wrong network")
    tx.state = ROOT / f"probe-{records[chain]['book']}-{expiry}.json"
    tx.hashes = json.loads(tx.state.read_text()) if tx.state.exists() else {}


def block_time():
    return int(tx.rpc("eth_getBlockByNumber", "latest", False)["timestamp"], 16)


def verify(chain):
    select(chain)
    m = records[chain]
    tx.require(m["underlying"] == tx.BASE and m["quote"] == tx.CASH, "Unexpected tokens")
    for k in ("book", "oracle", "maker", "quote", "clearing", "settlement", "lens"):
        tx.require(tx.digest(m[k]) == m["runtime"][k], "Unrecognized runtime: " + k)
    tx.require(
        address(m["book"], "oracle()") == m["oracle"] == address(m["settlement"], "oracle()"),
        "Wrong oracle",
    )
    tx.require(address(m["maker"], "book()") == m["book"], "Wrong maker")
    if chain == ARB:
        tx.require(
            address(source, "feed()") == FEED and address(source, "router()") == ARBITRUM_ROUTER,
            "Wrong feed",
        )
    else:
        tx.require(
            address(receiver, "source()") == source and address(receiver, "router()") == ROBINHOOD_ROUTER,
            "Wrong receiver",
        )
    print(chain, "verified", m["book"], "oracle", m["oracle"], flush=True)


def open_pair(chain):
    select(chain)
    m = records[chain]
    maker, book = m["maker"], m["book"]
    k = grid(m["seedReference"]["spot"])[0] * 10**6
    rows = f"[({k},true,10000000,20000000,1),({k},false,10000000,20000000,1)]"
    batch = tx.send(
        "pair", maker, tx.calldata("seed(uint64,(uint64,bool,uint64,uint64,uint32)[])", expiry, rows)
    )
    topic = tx.run("cast", "keccak", "Posted(uint256,bytes32,address,uint8,uint64,uint32)")
    posts = [
        log["topics"]
        for log in batch["logs"]
        if log["address"].lower() == book and log["topics"][0] == topic
    ]
    tx.require(
        len(posts) == 4 and all("0x" + x[3][-40:] == maker for x in posts), "Missing verification series"
    )
    ids = [int(x[1], 16) for x in posts]
    tx.send("cancel-bids", maker, tx.calldata("cancel(uint256[])", f"[{ids[0]},{ids[2]}]"))
    tx.send("test-funds", tx.CASH, tx.calldata("faucet()"))
    tx.send("approve-exact", tx.CASH, tx.calldata("approve(address,uint256)", book, 40_000))
    for i, wing in [(1, "true"), (3, "false")]:
        order = f"(({expiry},{k},{wing}),0,20000000,1,{expiry},0,0,{maker})"
        tx.send("fill-" + wing, book, tx.calldata(SUBMIT, order, f"[{ids[i]}]", 1))
    tx.require(
        int(tx.read(tx.CASH, "allowance(address,address)", tx.SIGNER, book), 16) == 0,
        "Residual test approval",
    )
    return [posts[1][2], posts[3][2]]


def paid(chain, keys, rid, price):
    select(chain)
    m = records[chain]
    tx.send(
        "long",
        m["book"],
        tx.calldata("claimAll(bytes32[],uint80[])", "[" + ",".join(keys) + "]", f"[{rid},{rid}]"),
    )
    for i, key in enumerate(keys):
        tx.send(
            f"writer-{i}", m["book"], tx.calldata("claim(bytes32,address,bool)", key, m["maker"], "false")
        )
        vault = "0x" + tx.read(m["clearing"], "vault(bytes32)", key)[-40:]
        tx.require(
            int(tx.read(vault, "outstanding()"), 16) == 0 and int(tx.read(vault, "fixing()"), 16) == price,
            "Payment incomplete",
        )
    tx.require(
        words(tx.read(m["settlement"], "observation(uint64)", expiry)) == (1, rid, price),
        "Wrong observation",
    )
    print(chain, "settled and paid", expiry, rid, price, flush=True)


def validate_round():
    select(ARB)
    rid, price = words(tx.read(source, "locate(uint64)", expiry))
    for idx in [rid - 1, rid]:
        actual, value, _, at, answered = words(tx.read(FEED, "getRoundData(uint80)", idx))
        tx.require(idx == actual and answered >= idx and 0 < value < 2**255, "Incomplete Chainlink round")
        tx.require((idx == rid) == (at >= expiry) and abs(at - expiry) <= 3600, "Invalid bracket")
    tx.require(price == value // 100, "Round price mismatch")
    print("Verified Chainlink bracket", expiry, rid, price, flush=True)
    return rid, price


def publish(rid):
    select(ARB)
    mid, sent = words(tx.read(source, "sent(address,uint64)", receiver, expiry))
    if not mid or block_time() >= sent + 3600:
        fee = relay_budget(
            int(tx.read(source, "relayFee(address,uint64,uint80)", receiver, expiry, rid), 16)
        )
        tx.send(
            f"relay-after-{sent}",
            source,
            tx.calldata("relay(address,uint64,uint80)", receiver, expiry, rid),
            value=fee,
        )
        mid, sent = words(tx.read(source, "sent(address,uint64)", receiver, expiry))
    tx.require(mid and sent, "Missing CCIP dispatch")
    print("CCIP", "0x" + format(mid, "064x"), flush=True)


def delivered(rid, price):
    select(RH)
    observed = words(tx.read(receiver, "report(uint64)", expiry))
    if observed[0] == 0:
        return False
    tx.require(
        observed[:2] == (rid, price)
        and observed[2]
        and int(tx.read(receiver, "priceAt(uint64,uint80)", expiry, rid), 16) == price,
        "Wrong CCIP report",
    )
    print("Delivered", "0x" + format(observed[2], "064x"), flush=True)
    return True


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--release", action="store_true")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--exercise", action="store_true")
    group.add_argument("--relay", action="store_true")
    parser.add_argument("--expiry", type=int)
    args = parser.parse_args()
    records = {n: manifest(n) for n in (ARB, RH)}
    source = records[ARB]["oracle"]
    receiver = records[RH]["oracle"]
    tx.require(records[RH]["pricing"]["source"] == source, "Mismatched books")
    if args.exercise or args.relay:
        tx.require(
            not tx.run("git", "status", "--porcelain")
            and tx.run("git", "rev-parse", "HEAD")
            == tx.run("git", "ls-remote", "origin", "refs/heads/main").split()[0],
            "Broadcast requires clean pushed main",
        )
        ROOT.mkdir(exist_ok=True)
        tx.wallet = [
            "--keystore",
            os.environ["TESTNET_KEYSTORE"],
            "--password-file",
            os.environ["TESTNET_PASSWORD_FILE"],
        ]
        tx.require(
            tx.run("cast", "wallet", "address", *tx.wallet).lower() == tx.SIGNER, "Wrong test operator"
        )
    if args.exercise:
        tx.require(args.release and not args.expiry, "Use --release --exercise for a fresh deployment")
        stamp = ROOT / ("exercise-" + source + ".txt")
        if not stamp.exists():
            stamp.write_text(str((int(time.time()) // 60 + 16) * 60))
        expiry = int(stamp.read_text())
    else:
        expiry = args.expiry or 0
        tx.require(expiry > 0 and expiry % 60 == 0, "Pass a UTC minute in seconds")
    print("Expiry", expiry, flush=True)
    for chain in (ARB, RH):
        verify(chain)
    if args.exercise:
        keys = {n: open_pair(n) for n in (ARB, RH)}
        end = time.monotonic() + 2100
        while True:
            select(ARB)
            if words(tx.read(source, "latest()"))[2] >= expiry:
                break
            tx.require(time.monotonic() < end, "Awaiting a post-expiry round")
            time.sleep(20)
    rid, price = validate_round()
    if args.exercise:
        paid(ARB, keys[ARB], rid, price)
    if not delivered(rid, price):
        if not (args.relay or args.exercise):
            raise SystemExit("Not delivered. Read-only check, no message sent.")
        publish(rid)
        end = time.monotonic() + 1800
        while not delivered(rid, price):
            tx.require(
                time.monotonic() < end, "Awaiting CCIP. Check explorer and resume using the same journal."
            )
            time.sleep(25)
    if args.exercise:
        paid(RH, keys[RH], rid, price)
