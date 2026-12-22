"""Fetch pinned npm release bytecode and execute the v3 integration suite offline."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile

root = Path(__file__).resolve().parents[1]
cache = root / "cache" / "upstream"
cache.mkdir(parents=True, exist_ok=True)
for package, version, name, sha in [
    ("v3-core", "1.0.1", "UniswapV3Factory", "141b001e2a376fff867cb24e0713b2834095cb1250c13aae263d9a646446d329"),
    ("v3-periphery", "1.4.4", "NonfungiblePositionManager", "7177174c4b8c66bd1d61e7c4127ee15e95f851edfb1a65ee8225b6ab4f818bd7"),
]:
    archive = cache / f"uniswap-{package}-{version}.tgz"
    if not archive.exists():
        subprocess.run(["npm", "pack", "--ignore-scripts", f"https://registry.npmjs.org/@uniswap/{package}/-/{package}-{version}.tgz"], cwd=cache, check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
        raise RuntimeError("Unexpected release archive: " + str(archive))
    with tarfile.open(archive) as tf:
        data = json.load(tf.extractfile(f"package/artifacts/contracts/{name}.sol/{name}.json"))
    (cache / (name + ".json")).write_text(json.dumps({"abi": data["abi"], "bytecode": {"object": data["bytecode"]}}))
    (cache / (name + ".bin")).write_bytes(bytes.fromhex(data["bytecode"][2:]))
subprocess.run(["forge", "test", "--match-contract", "UniswapIntegration", "-vv"],
               cwd=root, env=dict(os.environ, FOUNDRY_PROFILE="upstream"), check=True)
