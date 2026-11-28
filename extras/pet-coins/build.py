"""Build the H1/Y100 V1.41 pet-wallet utility."""
import argparse
import hashlib
import os
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", type=Path, default=ROOT / "sdk")
    parser.add_argument("--toolchain", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=ROOT / "dist/H1PetCoins.bda")
    args = parser.parse_args()

    os.environ["H1_GNU_BIN"] = str(args.toolchain.resolve())
    os.environ.setdefault("SOURCE_DATE_EPOCH", "1795737600")
    sys.path.insert(0, str(args.sdk.resolve()))
    from h1_bda.build import build_bda
    from h1_bda.validate import validate_bda

    output = args.output.resolve()
    data = build_bda(
        ROOT / "pet_coins.c", "\u5ba0\u7269\u91d1\u5e01", category=0x47, includes=[],
        compiler_flags=["-std=c99", "-Wall", "-Wextra", "-Werror", "-fexec-charset=GBK"],
        icon_png=ROOT / "icon.png",
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(data)
    result = validate_bda(output)
    if not result["ok"]:
        output.unlink()
        raise SystemExit(result["errors"])
    print(f"{output}\n{len(data)} bytes | SHA-256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
