#!/usr/bin/env python3
"""
Convert a mainnet bech32 address to its regtest ('bcrt') equivalent.

Purpose: demonstrate that you can write someone's exact address bytes into a
transaction on a PRIVATE chain, pay it, watch it confirm -- and the real owner
on mainnet still receives nothing, because regtest is a different network with
different coins. "Following the rules" of Bitcoin is precisely what keeps these
two worlds separate.

BIP173 bech32 (segwit v0).
"""
import sys

CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"


def bech32_polymod(values):
    gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
    chk = 1
    for v in values:
        b = chk >> 25
        chk = (chk & 0x1ffffff) << 5 ^ v
        for i in range(5):
            chk ^= gen[i] if ((b >> i) & 1) else 0
    return chk


def bech32_hrp_expand(hrp):
    return [ord(x) >> 5 for x in hrp] + [0] + [ord(x) & 31 for x in hrp]


def bech32_verify_checksum(hrp, data):
    return bech32_polymod(bech32_hrp_expand(hrp) + data) == 1


def bech32_create_checksum(hrp, data):
    values = bech32_hrp_expand(hrp) + data
    polymod = bech32_polymod(values + [0, 0, 0, 0, 0, 0]) ^ 1
    return [(polymod >> 5 * (5 - i)) & 31 for i in range(6)]


def bech32_encode(hrp, data):
    combined = data + bech32_create_checksum(hrp, data)
    return hrp + '1' + ''.join(CHARSET[d] for d in combined)


def bech32_decode(bech):
    bech = bech.lower()
    pos = bech.rfind('1')
    if pos < 1 or pos + 7 > len(bech):
        raise ValueError("malformed address")
    hrp = bech[:pos]
    data = [CHARSET.find(c) for c in bech[pos + 1:]]
    if -1 in data or not bech32_verify_checksum(hrp, data):
        raise ValueError("bad checksum / charset")
    return hrp, data[:-6]


def main():
    if len(sys.argv) != 2:
        print("usage: target_address_demo.py <bech32-address>", file=sys.stderr)
        sys.exit(2)
    addr = sys.argv[1]
    hrp, data = bech32_decode(addr)
    witver = data[0]               # witness version (0 for bc1q...)
    program = data[1:]             # 5-bit groups of the witness program
    regtest_addr = bech32_encode("bcrt", [witver] + program)
    print(regtest_addr)


if __name__ == "__main__":
    main()
