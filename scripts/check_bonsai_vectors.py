#!/usr/bin/env python3
import hashlib
import json
import os
import random
import struct
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VECTORS = ROOT / "crates/zafe-bonsai/tests/vectors/bonsai.json"
EMITTER = ["cargo", "run", "-q", "--example", "vectors_bonsai"]
NU7_BRANCH, NU8_BRANCH = 0x77190AD9, 0x42E13092
BLOCKS_PER_DAY = 3456
MEMO = b"thanks".hex()

HARD = 1 << 31
MAX_MONEY = 21_000_000 * 100_000_000
CONTEXT_STRING = b"Zcash PQ transparent keys"
PQ_SCRIPT_TYPE = 133273
SIGNING_CONTEXT = b"ZcashT"
SIGNATURE_BYTES = 7812
PUBLIC_KEY_BYTES = 40
MAX_INPUT_SCRIPT = 174_080
MAX_BODY = 10_000
MAX_CHECKS = 20
FINAL = 0xFFFFFFFF


def b2b(person, data, size=32, key=b""):
    return hashlib.blake2b(data, digest_size=size, person=person, key=key).digest()


def compact(n):
    if n < 253:
        return bytes([n])
    if n < 1 << 16:
        return b"\xfd" + struct.pack("<H", n)
    if n < 1 << 32:
        return b"\xfe" + struct.pack("<I", n)
    return b"\xff" + struct.pack("<Q", n)


def prf_expand(key, data):
    return b2b(b"Zcash_ExpandSeed", key + data, 64)


def ckd(sk, chain, index, lead, tag):
    assert HARD <= index < 1 << 32
    suffix = b"" if lead == 0 and tag == b"" else bytes([lead]) + tag
    out = prf_expand(chain, b"\xac" + sk + struct.pack("<I", index) + suffix)
    return out[:32], out[32:]


def registered_cryptovalue(seed, zip_number, path, last, tag, context=CONTEXT_STRING):
    assert 32 <= len(seed) <= 252
    master = b2b(b"ZIPRegistered_KD", bytes([len(context)]) + context + bytes([len(seed)]) + seed, 64)
    sk, chain = ckd(master[:32], master[32:], zip_number + HARD, 0, b"")
    for index in path:
        sk, chain = ckd(sk, chain, index + HARD, 0, b"")
    left, right = ckd(sk, chain, last + HARD, 1, tag)
    return left + right


def threshold_key_inputs(seed, coin_type, account, change=0, index=0, mode=0):
    value = registered_cryptovalue(seed, 48, [coin_type, account, PQ_SCRIPT_TYPE, change], index, bytes([1, mode]))
    return value[:40], value[40:60]


def field32(*numbers):
    return b"".join(struct.pack(">I", n) for n in numbers)


def parameter_hash():
    block = field32(20, 18, 10, 0, 3, 8, 7, 8, 7, 16, 9, 3, 53, 232, 1, 4)
    names = [(b"ZPQMSGv1", 16), (b"ZPQDGSv1", 16), (b"ZPQRNDv1", 16), (b"ZPQWOTv1", 8), (b"ZPQPRNv1", 16)]
    for name, width in names:
        block += field32(width) + name.ljust(width, b"\0")
    block += field32(11) + b"BLAKE2s-256"
    assert len(block) == 171
    return hashlib.blake2b(block).digest()


HEIGHTS = (8, 8, 16)
LIVE = (7, 7, 9)


def adrs(layer, tree, kind, a=0, b=0, c=0):
    return struct.pack(">BQBIII", layer, tree, kind, a, b, c)


class Hashes:
    def __init__(self, seed):
        self.seed = seed
        self.short = hashlib.blake2s(seed + bytes(44))
        self.wide = hashlib.blake2b(seed + bytes(108))

    def f(self, address, data):
        state = self.short.copy()
        state.update(address + data)
        return state.digest()[:20]

    def t(self, address, data):
        state = self.wide.copy()
        state.update(address + data)
        return state.digest()[:20]

    def digits(self, layer, tree, leaf, value, counter):
        data = self.seed + adrs(layer, tree, 0, leaf) + value + struct.pack(">I", counter)
        number = int.from_bytes(hashlib.blake2s(data, person=b"ZPQWOTv1").digest()[:20], "big")
        if number >> 159:
            return None
        found = [(number >> (3 * (52 - i))) & 7 for i in range(53)]
        return found if sum(found) == 232 else None

    def climb(self, node, index, siblings, address):
        for height, sibling in enumerate(siblings, 1):
            pair = sibling + node if index & 1 else node + sibling
            index >>= 1
            node = self.f(address(height, index), pair)
        return node


def message_fields(randomizer, public_key, message, context):
    framed = b"\0" + bytes([len(context)]) + context + message
    first = b2b(b"ZPQMSGv1", randomizer + public_key + framed, 64)
    digest = int.from_bytes(b2b(b"ZPQDGSv1", randomizer + public_key[:20] + first, 64), "big")
    leaves = [(digest >> (512 - 10 * (t + 1))) & 1023 for t in range(18)]
    return leaves, (digest >> 300) & 0xFFFFFFFF


def bonsai_verify(public_key, message, context, signature):
    if len(public_key) != 40 or len(signature) != SIGNATURE_BYTES or len(context) > 255:
        return False
    hashes = Hashes(public_key[:20])
    parts = [signature[:20]]
    leaves, position = message_fields(parts[0], public_key, message, context)
    at = 20

    def take(count, size=20):
        nonlocal at
        items = [signature[at + size * i:at + size * (i + 1)] for i in range(count)]
        at += size * count
        return items

    tree, leaf = position >> 8, position & 255
    roots = []
    for number, chosen in enumerate(leaves):
        secret, *siblings = take(11)
        absolute = 1024 * number + chosen
        node = hashes.f(adrs(0, tree, 3, leaf, 0, absolute), secret)
        roots.append(hashes.climb(node, absolute, siblings, lambda h, i: adrs(0, tree, 3, leaf, h, i)))
    value = hashes.t(adrs(0, tree, 4, leaf), b"".join(roots))
    index = position
    for layer, height in enumerate(HEIGHTS):
        tree, leaf = index >> height, index & ((1 << height) - 1)
        counter = struct.unpack(">I", take(1, 4)[0])[0]
        digits = hashes.digits(layer, tree, leaf, value, counter)
        if digits is None:
            return False
        ends = []
        for number, (node, digit) in enumerate(zip(take(53), digits)):
            for step in range(digit, 7):
                node = hashes.f(adrs(layer, tree, 0, leaf, number, step), node)
            ends.append(node)
        node = hashes.t(adrs(layer, tree, 1, leaf), b"".join(ends))
        value = hashes.climb(node, leaf, take(height), lambda h, i: adrs(layer, tree, 2, 0, h, i))
        index = tree
    return at == SIGNATURE_BYTES and value == public_key[20:]


class RegularKey:
    def __init__(self, secret, seed):
        assert len(secret) == 40 and len(seed) == 20
        params = parameter_hash()
        self.sk_seed = hashlib.blake2b(b"\0\0" + params, key=secret).digest()[:20]
        self.sk_prf = hashlib.blake2b(b"\0\1" + params, key=secret).digest()[:20]
        self.seed = seed
        self.hashes = Hashes(seed)
        self.top = self.subtree(2, 0)
        self.public = seed + self.top[-1][0]

    def chain(self, layer, tree, leaf, number, steps):
        node = self.hashes.f(adrs(layer, tree, 5, leaf, number), self.sk_seed)
        for step in range(steps):
            node = self.hashes.f(adrs(layer, tree, 0, leaf, number, step), node)
        return node

    def leaf(self, layer, tree, leaf):
        ends = b"".join(self.chain(layer, tree, leaf, i, 7) for i in range(53))
        return self.hashes.t(adrs(layer, tree, 1, leaf), ends)

    def levels(self, row, height, address):
        rows = [row]
        for level in range(1, height + 1):
            row = [self.hashes.f(address(level, i), row[2 * i] + row[2 * i + 1]) for i in range(len(row) // 2)]
            rows.append(row)
        return rows

    def subtree(self, layer, tree):
        live, height = LIVE[layer], HEIGHTS[layer]
        rows = self.levels([self.leaf(layer, tree, i) for i in range(1 << live)], live,
                           lambda h, i: adrs(layer, tree, 2, 0, h, i))
        for level in range(live, height):
            address = adrs(layer, tree, 2, 0, level, 1)
            sibling = b2b(b"ZPQPRNv1", self.seed + address, 64, self.sk_prf)[:20]
            rows[level].append(sibling)
            rows.append([self.hashes.f(adrs(layer, tree, 2, 0, level + 1, 0), rows[level][0] + sibling)])
        return rows

    def sign(self, message, context):
        framed = b"\0" + bytes([len(context)]) + context + message
        counter = 0
        while True:
            randomizer = b2b(b"ZPQRNDv1", self.seed + framed + struct.pack(">I", counter), 64, self.sk_prf)[:20]
            leaves, position = message_fields(randomizer, self.public, message, context)
            if position & 0xFE008080 == 0:
                break
            counter += 1
        out = [randomizer]
        tree, leaf = position >> 8, position & 255
        roots = []
        for number, chosen in enumerate(leaves):
            secrets = [self.hashes.f(adrs(0, tree, 6, leaf, 0, 1024 * number + i), self.sk_seed) for i in range(1024)]
            row = [self.hashes.f(adrs(0, tree, 3, leaf, 0, 1024 * number + i), s) for i, s in enumerate(secrets)]
            rows = self.levels(row, 10, lambda h, i: adrs(0, tree, 3, leaf, h, (number << (10 - h)) + i))
            out.append(secrets[chosen])
            out += [rows[h][(chosen >> h) ^ 1] for h in range(10)]
            roots.append(rows[10][0])
        value = self.hashes.t(adrs(0, tree, 4, leaf), b"".join(roots))
        index = position
        for layer, height in enumerate(HEIGHTS):
            tree, leaf = index >> height, index & ((1 << height) - 1)
            counter = 0
            while (digits := self.hashes.digits(layer, tree, leaf, value, counter)) is None:
                counter += 1
            out.append(struct.pack(">I", counter))
            out += [self.chain(layer, tree, leaf, i, digit) for i, digit in enumerate(digits)]
            rows = self.top if layer == 2 else self.subtree(layer, tree)
            out += [rows[h][(leaf >> h) ^ 1] for h in range(height)]
            value = rows[height][0]
            index = tree
        return b"".join(out)


def push(item):
    if item == b"":
        return b"\0"
    if len(item) == 1 and 1 <= item[0] <= 16:
        return bytes([0x50 + item[0]])
    if item == b"\x81":
        return b"\x4f"
    if len(item) <= 75:
        return bytes([len(item)]) + item
    if len(item) <= 0xFF:
        return b"\x4c" + bytes([len(item)]) + item
    if len(item) <= 0xFFFF:
        return b"\x4d" + struct.pack("<H", len(item)) + item
    return b"\x4e" + struct.pack("<I", len(item)) + item


def threshold_body(k, keys):
    n = len(keys)
    if not (2 <= n <= 20 and 1 <= k <= n and len(set(keys)) == n and all(len(x) == 40 for x in keys)):
        raise ValueError("not a ZIP 48 threshold")
    out = b""
    for position, key in enumerate(sorted(keys)):
        out += push(key) + (b"\xba" if position == 0 else b"\xbc")
    return out + push(bytes([k])) + b"\x9c"


def commitment(body):
    return b2b(b"ZcashIP273Script", body)


def threshold_input_script(k, keys, signatures):
    out = b"".join(push(signatures.get(key, b"")) for key in reversed(sorted(keys)))
    return out + push(threshold_body(k, keys))


def compact_len(n):
    return len(compact(n))


def threshold_input_size(k, n):
    body = 42 * n + (2 if k <= 16 else 3)
    script = 7815 * k + (n - k) + (2 if body <= 255 else 3) + body
    return script, 36 + 4 + 2 + compact_len(script) + script


def varint(value):
    out = b""
    while value >= 0x80:
        out += bytes([value & 0x7F | 0x80])
        value >>= 7
    return out + bytes([value])


def seed_fingerprint(seed):
    return b2b(b"Zcash_HD_Seed_FP", bytes([len(seed)]) + seed)


def key_origin(network, fingerprint, account, mode, child):
    path = [133 if network == "main" else 1, account, PQ_SCRIPT_TYPE, 0, child]
    return fingerprint + varint(48) + varint(len(path)) + b"".join(map(varint, path)) + bytes([1, mode])


def policy_export(network, k, start, cosigners):
    out = b"Z48P\1\0\0\0" + bytes([network != "main", 0, 1, k]) + varint(start) + varint(len(cosigners))
    for fingerprint, account, mode, keys in cosigners:
        out += b"\1" + key_origin(network, fingerprint, account, mode, start) if fingerprint else b"\0"
        out += varint(len(keys)) + b"".join(keys)
    return out


def policy_identifier(network, k, cosigners):
    origins = (key_origin(network, fingerprint, account, mode, 0) for fingerprint, account, mode, _ in cosigners)
    return b2b(b"ZcashZIP48PolID1", bytes([network != "main", 0, 1, k]) + varint(len(cosigners)) + b"".join(origins))


CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
HRP_SUFFIX = {"main": "", "test": "test", "regtest": "regtest"}


def polymod(values):
    check = 1
    for value in values:
        top = check >> 25
        check = (check & 0x1FFFFFF) << 5 ^ value
        for i, generator in enumerate((0x3B6A57B2, 0x26508E6D, 0x1EA119FA, 0x3D4233DD, 0x2A1462B3)):
            if top >> i & 1:
                check ^= generator
    return check


def bech32m(hrp, data):
    bits = int.from_bytes(data, "big") << (-8 * len(data) % 5)
    count = (8 * len(data) + 4) // 5
    values = [bits >> (5 * (count - 1 - i)) & 31 for i in range(count)]
    expanded = [ord(c) >> 5 for c in hrp] + [0] + [ord(c) & 31 for c in hrp]
    check = polymod(expanded + values + [0] * 6) ^ 0x2BC830A3
    values += [check >> (5 * (5 - i)) & 31 for i in range(6)]
    return hrp + "1" + "".join(CHARSET[v] for v in values)


def f4jumble(message):
    left_len = min(64, len(message) // 2)
    left, right = message[:left_len], message[left_len:]

    def g(i, u):
        out = b""
        for j in range((len(right) + 63) // 64):
            out += b2b(b"UA_F4Jumble_G" + bytes([i]) + struct.pack("<H", j), u, 64)
        return out[:len(right)]

    def h(i, u):
        return b2b(b"UA_F4Jumble_H" + bytes([i, 0, 0]), u, left_len)

    def xor(a, b):
        return bytes(x ^ y for x, y in zip(a, b))

    x = xor(right, g(0, left))
    y = xor(left, h(0, x))
    d = xor(x, g(1, y))
    return xor(y, h(1, d)) + d


def unified_address(network, items, prefix="tu"):
    hrp = prefix + HRP_SUFFIX[network]
    raw = b"".join(compact(kind) + compact(len(data)) + data for kind, data in sorted(items))
    return bech32m(hrp, f4jumble(raw + hrp.encode().ljust(16, b"\0")))


def threshold_address(network, k, keys):
    return unified_address(network, [(4, b"\x01" + commitment(threshold_body(k, keys)))])


class Malformed(Exception):
    pass


class Reader:
    def __init__(self, data):
        self.data, self.at = data, 0

    def take(self, n):
        if n > len(self.data) - self.at:
            raise Malformed("truncated")
        out = self.data[self.at:self.at + n]
        self.at += n
        return out

    def number(self, form):
        return struct.unpack(form, self.take(struct.calcsize(form)))[0]

    def compact(self):
        first = self.number("<B")
        if first < 253:
            return first
        value = self.number({253: "<H", 254: "<I", 255: "<Q"}[first])
        if len(compact(value)) != {253: 3, 254: 5, 255: 9}[first] or value > 0x02000000:
            raise Malformed("size")
        return value

    def blob(self):
        return self.take(self.compact())

    def end(self):
        if self.at != len(self.data):
            raise Malformed("trailing bytes")


def tagged(reader, value):
    count, last, out = reader.compact(), -1, {}
    for _ in range(count):
        kind, variant = reader.compact(), reader.compact()
        if kind <= last:
            raise Malformed("bundle order")
        last = kind
        out[kind] = (variant, value(reader))
    return out


def sighash_info(reader):
    info = reader.blob()
    if not info:
        raise Malformed("empty sighash info")
    if info[0] == 0 and len(info) != 1:
        raise Malformed("variant 0 with data")
    return info


def parse_transparent(effect, auth):
    r = Reader(effect)
    t = {"vin": [(r.take(36), r.number("<I")) for _ in range(r.compact())]}
    t["vout"] = [(r.number("<q"), r.blob()) for _ in range(r.compact())]
    t["pq_in"] = [(r.take(36), r.number("<I")) for _ in range(r.compact())]
    t["pq_out"] = [(r.number("<q"), r.number("<B"), r.number("<B"), r.take(32)) for _ in range(r.compact())]
    spends = len(t["vin"]) + len(t["pq_in"])
    if not spends + len(t["vout"]) + len(t["pq_out"]):
        raise Malformed("empty transparent bundle")
    t["lock_time"] = r.number("<I") if spends else 0
    r.end()
    if (auth is not None) != (spends > 0):
        raise Malformed("transparent authorization")
    r = Reader(auth or b"")
    t["vin_auth"] = [(sighash_info(r), r.blob()) for _ in t["vin"]]
    t["pq_auth"] = [(sighash_info(r), r.blob()) for _ in t["pq_in"]]
    r.end()
    return t


def parse_actions(effect, auth):
    r = Reader(effect)
    out = {"actions": [r.take(820) for _ in range(r.compact())]}
    out["flags"] = r.take(1)
    r.end()
    r = Reader(auth)
    out["anchor"], out["proof"] = r.take(32), r.blob()
    out["signatures"] = [(sighash_info(r), r.take(64)) for _ in range(len(out["actions"]) + 1)]
    r.end()
    if len(out["proof"]) != 2720 + 2272 * len(out["actions"]):
        raise Malformed("proof size")
    return out


def parse_v7(data):
    r = Reader(data)
    tx = {"size": len(data)}
    if r.number("<I") != 0x80000007 or r.number("<I") != 0x8787A320:
        raise Malformed("not version 7")
    tx["branch"], tx["expiry"] = r.number("<I"), r.number("<I")
    tx["deltas"] = tagged(r, lambda r: r.number("<q"))
    tx["effects"] = tagged(r, Reader.blob)
    tx["auth"] = tagged(r, Reader.blob)
    r.end()
    if any(value == 0 for _, value in tx["deltas"].values()):
        raise Malformed("zero delta")
    if not set(tx["auth"]) <= set(tx["effects"]):
        raise Malformed("authorization without effects")
    variants = [m for m in (tx["deltas"], tx["effects"], tx["auth"])]
    for kind in set().union(*variants):
        if len({m[kind][0] for m in variants if kind in m}) != 1:
            raise Malformed("variants differ")

    def both(kind):
        return tx["effects"][kind][1], tx["auth"].get(kind, (0, None))[1]

    tx["transparent"] = parse_transparent(*both(0)) if 0 in tx["effects"] else None
    tx["shielded"] = {kind: parse_actions(*both(kind)) for kind in (3, 4) if kind in tx["effects"]}
    return tx


def output_bytes(output):
    return struct.pack("<q", output[0]) + compact(len(output[1])) + output[1]


def coin_bytes(coin):
    return struct.pack("<qBB", *coin[:3]) + coin[3]


def transparent_effects(t):
    pq = compact(len(t["pq_in"])) + b"".join(p + struct.pack("<I", s) for p, s in t["pq_in"])
    pq += compact(len(t["pq_out"])) + b"".join(coin_bytes(o) for o in t["pq_out"])
    data = b2b(b"ZTxIdPrevoutHash", b"".join(p for p, _ in t["vin"]))
    data += b2b(b"ZTxIdSequencHash", b"".join(struct.pack("<I", s) for _, s in t["vin"]))
    data += b2b(b"ZTxIdOutputsHash", b"".join(map(output_bytes, t["vout"])))
    data += b2b(b"ZTxIdPqTrnspHash", pq)
    if t["vin"] or t["pq_in"]:
        data += struct.pack("<I", t["lock_time"])
    return b2b(b"ZTxIdTranspaH_v7", data)


ACTION_TAGS = {3: (b"ZTxIdOrchardH_v7", b"ZTxIdOrcActCHash", b"ZTxIdOrcActMHash", b"ZTxIdOrcActNHash", b"ZTxAuthOrchaH_v7"),
               4: (b"ZTxIdIronwd_Hash", b"ZTxIdIrnActCH_v6", b"ZTxIdIrnActMH_v6", b"ZTxIdIrnActNH_v6", b"ZTxAuthIrnwdHash")}


def action_effects(kind, bundle):
    top, small, memos, rest, _ = ACTION_TAGS[kind]
    a = bundle["actions"]
    data = b2b(small, b"".join(x[32:64] + x[96:160] + x[160:212] for x in a))
    data += b2b(memos, b"".join(x[212:724] for x in a))
    data += b2b(rest, b"".join(x[:32] + x[64:96] + x[724:740] + x[740:820] for x in a))
    return b2b(top, data + bundle["flags"])


def auth_record(record):
    return compact(len(record[0])) + record[0] + compact(len(record[1])) + record[1]


def txid(tx):
    header = b2b(b"ZTxIdHeadersH_v7", struct.pack("<IIII", 0x80000007, 0x8787A320, tx["branch"], tx["expiry"]))
    deltas = b"".join(compact(k) + compact(v) + struct.pack("<q", x) for k, (v, x) in tx["deltas"].items())
    bundles = b""
    for kind, (variant, _) in tx["effects"].items():
        if kind == 0:
            digest = transparent_effects(tx["transparent"])
        else:
            digest = action_effects(kind, tx["shielded"][kind])
        bundles += compact(kind) + compact(variant) + digest
    data = header + b2b(b"ZTxIdVPDeltaHash", deltas) + b2b(b"ZTxIdEffBnd_Hash", bundles)
    return b2b(b"ZcashTxHash_" + struct.pack("<I", tx["branch"]), data)


def auth_digest(tx):
    bundles = b""
    for kind, (variant, _) in tx["auth"].items():
        if kind == 0:
            t = tx["transparent"]
            pq = b2b(b"ZTxAuthPqTrnHash", b"".join(map(auth_record, t["pq_auth"])))
            digest = b2b(b"ZTxAuthTransH_v7", b"".join(map(auth_record, t["vin_auth"])) + pq)
        else:
            s = tx["shielded"][kind]
            signatures = b"".join(compact(len(i)) + i + x for i, x in s["signatures"])
            digest = b2b(ACTION_TAGS[kind][4], s["anchor"] + s["proof"] + signatures)
        bundles += compact(kind) + compact(variant) + digest
    return b2b(b"ZTxAuthHash_" + struct.pack("<I", tx["branch"]), b2b(b"ZTxAuthBnd__Hash", bundles))


def signature_digest(tx, legacy_coins, pq_coins, kind, context):
    data = b"\0" + txid(tx)
    data += b2b(b"ZTxTrAmountsHash", b"".join(struct.pack("<q", c[0]) for c in legacy_coins))
    data += b2b(b"ZTxTrScriptsHash", b"".join(compact(len(c[1])) + c[1] for c in legacy_coins))
    data += b2b(b"ZTxPqSpentOutHsh", b"".join(map(coin_bytes, pq_coins)))
    return b2b(b"ZcashSigHash_v7_", data + compact(kind) + compact(0) + context)


def legacy_digest(tx, legacy_coins, pq_coins, index):
    prevout, sequence = tx["transparent"]["vin"][index]
    context = prevout + output_bytes(legacy_coins[index]) + struct.pack("<IH", sequence, index)
    return signature_digest(tx, legacy_coins, pq_coins, 0, context)


def pq_digest(tx, legacy_coins, pq_coins, index):
    prevout, sequence = tx["transparent"]["pq_in"][index]
    context = b"ZTxPqSigContext_" + prevout + coin_bytes(pq_coins[index]) + struct.pack("<IH", sequence, index)
    return signature_digest(tx, legacy_coins, pq_coins, 0, context)


class Invalid(Exception):
    pass


def need(condition, reason):
    if not condition:
        raise Invalid(reason)


def operations(script):
    at = 0
    while at < len(script):
        op, start = script[at], at
        at += 1
        item = None
        if op <= 0x4E:
            size = op
            if op >= 0x4C:
                width = 1 << (op - 0x4C)
                need(at + width <= len(script), "truncated push")
                size = int.from_bytes(script[at:at + width], "little")
                at += width
            need(at + size <= len(script), "truncated push")
            item = script[at:at + size]
            at += size
        elif op == 0x4F:
            item = b"\x81"
        elif 0x51 <= op <= 0x60:
            item = bytes([op - 0x50])
        yield op, item, script[start:at]


def script_number(item, size=4):
    need(len(item) <= size, "number size")
    if not item:
        return 0
    need(item[-1] & 0x7F or (len(item) > 1 and item[-2] & 0x80), "number encoding")
    value = int.from_bytes(item, "little")
    top = 1 << (8 * len(item) - 1)
    return -(value ^ top) if value & top else value


def script_item(number):
    if number == 0:
        return b""
    size = (abs(number).bit_length() + 8) // 8
    return (abs(number) | (number < 0) << (8 * size - 1)).to_bytes(size, "little")


FORBIDDEN = {0xAC, 0xAD, 0xAE, 0xAF, 0xA6, 0xA7, 0xA9, 0x6E, 0x6F, 0x78, 0x70, 0x79, 0x7D}
TIME_LOCK = 500_000_000


def split_input_script(script):
    need(len(script) <= MAX_INPUT_SCRIPT, "input script size")
    items = []
    for _, item, raw in operations(script):
        need(item is not None, "input script opcode")
        need(raw == push(item), "push encoding")
        items.append(item)
        need(len(items) <= 1000, "input script pushes")
    need(items, "empty input script")
    *arguments, body = items
    need(all(len(a) <= SIGNATURE_BYTES for a in arguments), "argument size")
    need(len(body) <= MAX_BODY, "body size")
    return arguments, body


def spend(coin, script, digest, sequence, lock_time, verify=bonsai_verify):
    arguments, body = split_input_script(script)
    need(coin[1:3] == (0, 1), "undefined scheme")
    need(commitment(body) == coin[3], "commitment")
    program = list(operations(body))
    need(not any(op in FORBIDDEN for op, _, _ in program), "forbidden opcode")
    need(all(item is None or len(item) <= 520 for _, item, _ in program), "literal size")
    need(sum(op > 0x60 for op, _, _ in program) <= 201, "operation count")
    budget = min(len(script) // SIGNATURE_BYTES, MAX_CHECKS)
    stack = list(arguments)

    def limits():
        need(len(stack) <= 1000 and sum(map(len, stack)) <= 1 << 20, "stack size")

    def pop():
        need(stack, "stack underflow")
        return stack.pop()

    def check(signature, key):
        nonlocal budget
        if not signature:
            need(len(key) == PUBLIC_KEY_BYTES, "key size")
            return False
        budget -= 1
        need(budget >= 0, "check budget")
        need(len(key) == PUBLIC_KEY_BYTES, "key size")
        need(len(signature) == SIGNATURE_BYTES, "signature size")
        need(verify(key, digest, SIGNING_CONTEXT, signature), "signature")
        return True

    limits()
    for op, item, raw in program:
        if item is not None:
            need(raw == push(item), "push encoding")
            stack.append(item)
        elif op == 0xBA:
            key = pop()
            stack.append(b"\x01" if check(pop(), key) else b"")
        elif op == 0xBB:
            key = pop()
            need(check(pop(), key), "verify")
        elif op == 0xBC:
            key, count, signature = pop(), pop(), pop()
            passed = check(signature, key)
            stack.append(script_item(script_number(count) + passed))
        elif op == 0x9C:
            right, left = script_number(pop()), script_number(pop())
            stack.append(b"\x01" if left == right else b"")
        elif op == 0x75:
            pop()
        elif op == 0xB1:
            need(stack, "stack underflow")
            lock = script_number(stack[-1], 5)
            need(lock >= 0 and (lock < TIME_LOCK) == (lock_time < TIME_LOCK) and lock <= lock_time, "lock time")
            need(sequence != FINAL, "final sequence")
        else:
            raise Invalid(f"opcode {op:#x} outside this evaluator")
        limits()
    need(len(stack) == 1, "one item left")
    need(any(stack[0][:-1]) or stack[0][-1:] not in (b"", b"\0", b"\x80"), "false")


def minable(tx, height):
    t = tx["transparent"]
    sequences = [s for _, s in t["vin"] + t["pq_in"]]
    final = t["lock_time"] == 0 or all(s == FINAL for s in sequences)
    if not final:
        assert t["lock_time"] < TIME_LOCK
        final = t["lock_time"] < height
    return final and (tx["expiry"] == 0 or height <= tx["expiry"])


def validate(tx, legacy_coins, pq_coins, branch, height, verify=bonsai_verify):
    t = tx["transparent"]
    need(tx["branch"] == branch, "branch id")
    need(all(v == 0 and k in (0, 2, 3, 4, 5, 6) for m in ("deltas", "effects", "auth") for k, (v, _) in tx[m].items()),
         "bundle type")
    need(all(p != bytes(32) + b"\xff" * 4 for p, _ in t["pq_in"]), "null outpoint")
    need(len({p for p, _ in t["vin"] + t["pq_in"]}) == len(t["vin"] + t["pq_in"]), "outpoint spent twice")
    need(all(o[1:3] == (0, 1) for o in t["pq_out"]), "undefined scheme")
    need(all(0 <= o[0] <= MAX_MONEY for o in t["pq_out"] + t["vout"]), "value range")
    paid = sum(c[0] for c in legacy_coins + pq_coins) - sum(o[0] for o in t["pq_out"] + t["vout"])
    need(tx["deltas"].get(0, (0, 0))[1] == paid, "transparent delta")
    need(sum(v for _, v in tx["deltas"].values()) == 0, "balance")
    need(tx["deltas"].get(5, (0, 0))[1] <= 0, "fee sign")
    need(minable(tx, height), "not minable at this height")
    for index, (info, script) in enumerate(t["pq_auth"]):
        need(info == b"\0", "sighash variant")
        spend(pq_coins[index], script, pq_digest(tx, legacy_coins, pq_coins, index),
              t["pq_in"][index][1], t["lock_time"], verify)


def ceiling(a, b):
    return -(-a // b)


def conventional_fee(tx, marginal=1000):
    t = tx["transparent"] or {"vin_auth": [], "pq_auth": [], "vout": [], "pq_out": []}
    legacy = sum(40 + len(auth_record(a)) for a in t["vin_auth"])
    quantum = sum(40 + len(auth_record(a)) for a in t["pq_auth"])
    outputs = sum(len(output_bytes(o)) for o in t["vout"]) + 42 * len(t["pq_out"])
    actions = max(ceiling(5 * legacy + quantum, 800), ceiling(outputs, 34))
    actions += sum(len(b["actions"]) for b in tx["shielded"].values())
    return marginal * max(2, actions)


def dust_threshold(size=42, input_size=148, rate=100):
    return 3 * ((size + input_size) * rate // 1000)


BASE58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
LEGACY = {("main", "p2pkh"): b"\x1c\xb8", ("main", "p2sh"): b"\x1c\xbd",
          ("test", "p2pkh"): b"\x1d\x25", ("test", "p2sh"): b"\x1c\xba"}


def base58check(data):
    data += hashlib.sha256(hashlib.sha256(data).digest()).digest()[:4]
    number, out = int.from_bytes(data, "big"), ""
    while number:
        number, digit = divmod(number, 58)
        out = BASE58[digit] + out
    return "1" * (len(data) - len(data.lstrip(b"\0"))) + out


def payee_address(network, kind, target):
    if kind == "quantum":
        return unified_address(network, [(4, b"\x01" + target)])
    if kind == "shielded":
        return unified_address(network, [(3, target)], "zu")
    return base58check(LEGACY["main" if network == "main" else "test", kind] + target)


def legacy_script(kind, target):
    if kind == "p2pkh":
        return b"\x76\xa9\x14" + target + b"\x88\xac"
    return b"\xa9\x14" + target + b"\x87"


def serialize_v7(coins, outputs, pq_outputs, sequence, lock_time, expiry, scripts):
    paid = sum(value for _, value in coins) - sum(o[0] for o in outputs + pq_outputs)
    effect = compact(0) + compact(len(outputs)) + b"".join(map(output_bytes, outputs))
    effect += compact(len(coins)) + b"".join(p + struct.pack("<I", sequence) for p, _ in coins)
    effect += compact(len(pq_outputs)) + b"".join(map(coin_bytes, pq_outputs)) + struct.pack("<I", lock_time)
    auth = b"".join(b"\x01\x00" + compact(len(s)) + s for s in scripts)
    out = struct.pack("<IIII", 0x80000007, 0x8787A320, NU8_BRANCH, expiry)
    out += b"\x02\x00\x00" + struct.pack("<q", paid) + b"\x05\x00" + struct.pack("<q", -paid)
    out += b"\x01\x00\x00" + compact(len(effect)) + effect
    return out + b"\x01\x00\x00" + compact(len(auth)) + auth


@lru_cache(maxsize=None)
def member(seed, coin_type, account):
    return RegularKey(*threshold_key_inputs(bytes.fromhex(seed), coin_type, account))


def members(case, group):
    account, required, seeds = case[group]
    return required, [member(seed, 133 if case["network"] == "main" else 1, account) for seed in seeds]


def same(name, found, expected):
    if found != expected:
        raise AssertionError(f"{name}: {str(found)[:200]} is not {str(expected)[:200]}")


def refused(name, reason, attempt):
    try:
        attempt()
    except Invalid as error:
        same(name, str(error), reason)
        return
    raise AssertionError(f"{name}: accepted")


def check_vault(case):
    required, keys = members(case, "from")
    public = [key.public for key in keys]
    account, _, seeds = case["from"]
    listed = [(seed_fingerprint(seed), key) for key, seed in
              sorted((key.public, bytes.fromhex(seed)) for key, seed in zip(keys, seeds))]
    cosigners = [(fingerprint, account, 0, [key]) for fingerprint, key in listed]
    same("policy", case["policy"], policy_export(case["network"], required, 0, cosigners).hex())
    same("policy identifier", case["policy_id"], policy_identifier(case["network"], required, cosigners).hex())
    same("address", case["address"], threshold_address(case["network"], required, public))
    script, size = threshold_input_size(required, len(keys))
    same("fee of one coin", case["one_coin_fee"], 1000 * max(2, ceiling(size, 800)))
    empty = threshold_input_script(required, public, {key: bytes(SIGNATURE_BYTES) for key in public[:required]})
    same("input script size", len(empty), script)


def expected_times(case):
    if case["delay_days"] == 0:
        return 0, case["tip"] + case["window"], FINAL
    lock_time = case["tip"] + (1 + case["delay_days"]) * BLOCKS_PER_DAY
    return lock_time, lock_time + 2 * BLOCKS_PER_DAY, FINAL - 1


def check_spend(case):
    check_vault(case)
    required, keys = members(case, "from")
    home_required, home_keys = members(case, "to")
    public = [key.public for key in keys]
    own = commitment(threshold_body(required, public))
    next_home = commitment(threshold_body(home_required, [key.public for key in home_keys]))
    home = next_home if case["kind"] == "forward" else own
    coins = [(bytes.fromhex(txid_) + struct.pack("<I", index), value) for txid_, index, value in case["coins"]]
    if case["kind"] == "cancel":
        coins = [max(coins, key=lambda coin: coin[1])]
    outputs, pq_outputs = [], []
    for kind, target, address, value in case["payees"]:
        target = bytes.fromhex(target)
        same("payee address", address, payee_address(case["network"], kind, target))
        if kind == "quantum":
            pq_outputs.append((value, 0, 1, target))
        elif kind != "shielded":
            outputs.append((value, legacy_script(kind, target)))
    pq_outputs += [(value, 0, 1, home) for value in case["change"]]
    lock_time, expiry, sequence = expected_times(case)
    same("lock time and expiry", (case["lock_time"], case["expiry"]), (lock_time, expiry))
    spent = [(value, 0, 1, own) for _, value in coins]
    signers = [keys[position] for position in case["signers"][:required]]
    if "tx" in case:
        raw = bytes.fromhex(case["tx"])
    else:
        blank = threshold_input_script(required, public, {key.public: bytes(SIGNATURE_BYTES) for key in signers})
        unsigned = parse_v7(serialize_v7(coins, outputs, pq_outputs, sequence, lock_time, expiry, [blank] * len(coins)))
        scripts = []
        for index in range(len(coins)):
            digest = pq_digest(unsigned, [], spent, index)
            signatures = {key.public: key.sign(digest, SIGNING_CONTEXT) for key in signers}
            scripts.append(threshold_input_script(required, public, signatures))
        raw = serialize_v7(coins, outputs, pq_outputs, sequence, lock_time, expiry, scripts)
        same("transaction", case["tx_sha256"], hashlib.sha256(raw).hexdigest())
    tx = parse_v7(raw)
    shown = tx["transparent"]
    same("inputs", shown["pq_in"], [(prevout, sequence) for prevout, _ in coins])
    same("outputs", (shown["vout"], shown["pq_out"]), (outputs, pq_outputs))
    same("txid", case["txid"], txid(tx).hex())
    same("auth digest", case["auth_digest"], auth_digest(tx).hex())
    same("fee", (case["fee"], case["fee"]), (conventional_fee(tx), -tx["deltas"][5][1]))
    if not all(value >= dust_threshold() for value in case["change"]) or len(case["change"]) > 4:
        raise AssertionError("change")
    if case["kind"] == "forward" or next_home != own:
        found = [[len(outputs) + i, o[0]] for i, o in enumerate(pq_outputs) if o[3] == next_home]
        same("received coins", case["received"], found)
    first = lock_time + 1 if lock_time else case["tip"] + 1
    for height in (first, expiry):
        validate(tx, [], spent, NU8_BRANCH, height)
    check_refusals(tx, spent, required, keys, first, expiry)


def check_refusals(tx, spent, required, keys, first, expiry):
    shown, late = tx["transparent"], "not minable at this height"
    if shown["lock_time"]:
        refused("one block early", late, lambda: validate(tx, [], spent, NU8_BRANCH, first - 1))
    refused("one block late", late, lambda: validate(tx, [], spent, NU8_BRANCH, expiry + 1))
    refused("another branch", "branch id", lambda: validate(tx, [], spent, NU7_BRANCH, first))
    digest, script = pq_digest(tx, [], spent, 0), shown["pq_auth"][0][1]
    lock_time, sequence = shown["lock_time"], shown["pq_in"][0][1]
    arguments, body = split_input_script(script)
    signed = [i for i, argument in enumerate(arguments) if argument]
    ordered = sorted(keys, key=lambda key: key.public, reverse=True)
    signer = ordered[signed[0]]

    def attempt(items, locking=body, coin=spent[0], signed_digest=digest):
        script = b"".join(map(push, items)) + push(locking)
        return lambda: spend(coin, script, signed_digest, sequence, lock_time)

    def with_items(*changes):
        items = list(arguments)
        for position, item in changes:
            items[position] = item
        return items

    def body_of(count, listed):
        checks = b"".join(push(key) + (b"\xba" if i == 0 else b"\xbc") for i, key in enumerate(listed))
        return checks + push(bytes([count])) + b"\x9c"

    refused("k-1 signatures", "false", attempt(with_items((signed[0], b""))))
    refused("swapped signatures", "signature", attempt(with_items(
        (signed[0], arguments[signed[1]]), (signed[1], arguments[signed[0]]))))
    refused("one signature twice", "signature", attempt(with_items((signed[1], arguments[signed[0]]))))
    if len(signed) < len(keys):
        unsigned = arguments.index(b"")
        extra = ordered[unsigned].sign(digest, SIGNING_CONTEXT)
        refused("k+1 signatures", "false", attempt(with_items((unsigned, extra))))
        attempt(with_items((unsigned, extra), (signed[0], b"")))()
    changed = dict(tx, branch=NU7_BRANCH)
    refused("other branch's digest", "signature", attempt(arguments, signed_digest=pq_digest(changed, [], spent, 0)))
    for name, value in (("lock_time", lock_time + 1), ("pq_in", [(p, s - 1) for p, s in shown["pq_in"]])):
        changed = dict(tx, transparent=dict(shown, **{name: value}))
        refused(f"changed {name}", "signature", attempt(arguments, signed_digest=pq_digest(changed, [], spent, 0)))
    refused("extra argument", "one item left", attempt([b"\x01", *arguments]))
    public = sorted(key.public for key in keys)
    refused("fewer required", "commitment", attempt(arguments, body_of(required - 1, public)))
    refused("unsorted keys", "commitment", attempt(arguments[::-1], body_of(required, public[::-1])))
    repeated = body_of(required, [signer.public] * required)
    refused("repeated key", "commitment", attempt([arguments[signed[0]]] * required, repeated))
    try:
        threshold_body(required, [signer.public] * len(keys))
    except ValueError:
        return
    raise AssertionError("a repeated key makes a vault")


def check_member_seed(case):
    found = member_seed_row(case["network"], case["set"], bytes.fromhex(case["sig_seed"]), bytes.fromhex(case["enc_seed"]))
    same("member seed", case, found)


def check_policies(published):
    first = (b"\x07" * 32, 3, 0, [b"\x03" * 40, b"\x02" * 40])
    second = (b"\x06" * 32, 3, 1, [b"\x01" * 40])
    hidden = (None, *second[1:])
    same("ZIP 48 policy", policy_export("test", 1, 0, [first, second]).hex(), published["zip48_policy"])
    same("ZIP 48 identifier", policy_identifier("test", 1, [first, second]).hex(), published["zip48_policy_id"])
    same("ZIP 48 policy without an origin", policy_export("test", 1, 0, [first, hidden]).hex(),
         published["zip48_policy_without_an_origin"])
    later = [(b"\x08" * 32, 3, 0, [b"\x04" * 40]), (None, 3, 0, [b"\x05" * 40])]
    same("ZIP 48 partial policy", policy_export("test", 1, 9, later).hex(), published["zip48_partial_policy"])
    same("ZIP 48 partial commitment", commitment(threshold_body(1, [keys[0] for *_, keys in later])).hex(),
         published["zip48_partial_commitment"])


def check_published(published):
    check_policies(published)
    found = published["zip48_commitment"]
    keys = [bytes.fromhex(key) for key in found["keys"]]
    same("ZIP 48 commitment", commitment(threshold_body(found["required"], keys)).hex(), found["commitment"])
    for required, count, script, size, actions in published["zip48_sizes"]:
        same("ZIP 48 sizes", (*threshold_input_size(required, count), ceiling(size, 800)), (script, size, actions))
    for row in published["zip333_regular"]:
        path = [133 if row["network"] == "mainnet" else 1, row["account"], row["scope"]]
        value = registered_cryptovalue(bytes.fromhex(row["seed"]), 333, path, row["index"], b"\x01\x00")
        key = RegularKey(value[:40], value[40:60])
        same("ZIP 333 key", key.public.hex(), row["public_key"])
        same("ZIP 333 receiver", "01" + commitment(push(key.public) + b"\xba").hex(), row["receiver"])
    row = {name: bytes.fromhex(value) for name, value in published["zip273_spend"].items()}
    coin = (1_000_000, 0, 1, row["commitment"])
    tx = parse_v7(row["tx"])
    same("ZIP 273 digest", pq_digest(tx, [], [coin], 0), row["digest"])
    validate(tx, [], [coin], NU8_BRANCH, 1)
    signature = split_input_script(tx["transparent"]["pq_auth"][0][1])[0][0]
    same("ZIP 273 signature", RegularKey(row["k"], row["s"]).sign(row["digest"], SIGNING_CONTEXT), signature)


def emitter_line(name, case):
    def group(which):
        account, required, seeds = case[which]
        return f"{account}:{required}:{','.join(seeds)}"

    delay = case["delay_days"]
    memo = {"shielded": ":" + MEMO}
    coins = ",".join(f"{txid_}:{index}:{value}" for txid_, index, value in case["coins"])
    payees = ",".join(f"{address}:{value}{memo.get(kind, '')}" for kind, _, address, value in case["payees"])
    return " ".join([name, "spend", case["network"], case["kind"], group("from"), group("to"), str(case["tip"]),
                     str(case["window"]), str(delay), f"0:{delay}" if delay else "-", coins, payees or "-",
                     ",".join(map(str, case["signers"]))])


def member_seed_row(network, account, sig_seed, enc_seed):
    seed = hashlib.blake2b(sig_seed + enc_seed, digest_size=64, person=b"Zafe_MemberSeed_").digest()
    coin_type = 133 if network == "main" else 1
    keys = [member(seed.hex(), coin_type, account + step).public.hex() for step in (0, 1)]
    return {"network": network, "set": account, "sig_seed": sig_seed.hex(), "enc_seed": enc_seed.hex(),
            "seed": seed.hex(), "fingerprint": seed_fingerprint(seed).hex(),
            "public_key": keys[0], "next_public_key": keys[1]}


def random_case(pick, seeds, network, count, required, kind):
    chosen = pick.sample(seeds, count)
    tip = {"main": 3_700_000, "test": 4_800_000, "regtest": 4_000_000}[network] + pick.randrange(1000)
    case = {"network": network, "kind": kind, "from": [0, required, chosen], "to": [1, 2, seeds[:2]], "tip": tip,
            "window": pick.choice([1, 7, 30]) * BLOCKS_PER_DAY, "payees": [],
            "delay_days": pick.choice([0, 1, 3, 7]) if kind == "pay" else 0,
            "signers": pick.sample(range(count), min(count, required + pick.randrange(2)))}
    to = [member(seed, 133 if network == "main" else 1, 1).public for seed in seeds[:2]]
    for _ in range(pick.randrange(1, 5) if kind == "pay" else 0):
        name = pick.choice(["p2pkh", "p2sh", "quantum", "home"])
        target = pick.randbytes(32 if name == "quantum" else 20)
        if name == "home":
            name, target = "quantum", commitment(threshold_body(2, to))
        value = pick.choice([57, pick.randrange(57, 1 << 28)])
        case["payees"].append([name, target.hex(), payee_address(network, name, target), value])
    inputs = 1 if required > 3 else pick.randrange(1, 3)
    case["coins"] = [[pick.randbytes(32).hex(), pick.randrange(4), pick.randrange(1 << 31, 1 << 34)]
                     for _ in range(inputs)]
    return case


def emit(lines):
    run = subprocess.run(EMITTER, input="".join(line + "\n" for line in lines), capture_output=True, text=True, check=True, cwd=ROOT)
    return [json.loads(row) for row in run.stdout.splitlines()]


def write_vectors():
    known = json.loads(VECTORS.read_text())
    pick = random.Random(48)
    seeds = [hashlib.blake2b(b"zafe bonsai vector" + bytes([i])).hexdigest() for i in range(10)]
    networks = ["main", "test", "regtest"]
    kinds = ["pay", "pay", "forward", "pay", "home", "pay", "cancel"]
    pairs = [(count, required) for count in range(2, 11) for required in range(2, count + 1)]
    cases = [random_case(pick, seeds, networks[i % 3], count, required, kinds[i % 7])
             for i, (count, required) in enumerate(pairs)]
    shielded = random_case(pick, seeds, "main", 3, 2, "pay")
    receiver = known["published"]["orchard_receiver"]
    address = payee_address("main", "shielded", bytes.fromhex(receiver))
    shielded["payees"].append(["shielded", receiver, address, 5000])
    shielded["coins"] = shielded["coins"][:1]
    cases.append(shielded)
    lines = []
    for number, case in enumerate(cases):
        account, required, chosen = case["from"]
        lines.append(emitter_line(f"s{number}", case))
        lines.append(f"v{number} vault {case['network']} {account}:{required}:{','.join(chosen)} {case['tip'] + 1}")
    jobs = os.cpu_count() or 1
    with ThreadPoolExecutor(jobs) as pool:
        rows = [row for part in pool.map(emit, (lines[i::jobs] for i in range(jobs))) for row in part]
    answers = {row["case"]: row for row in rows}
    for number, case in enumerate(cases):
        spent, vault = answers[f"s{number}"], answers[f"v{number}"]
        raw = bytes.fromhex(spent["tx"])
        paid = sum(kind == "quantum" for kind, *_ in case["payees"])
        case.update(address=vault["address"], policy=vault["policy"], policy_id=vault["policy_id"], one_coin_fee=int(vault["one_coin_fee"]), fee=int(spent["fee"]),
                    lock_time=int(spent["lock_height"]), expiry=int(spent["expiry"]), txid=spent["txid"],
                    auth_digest=spent["auth_digest"],
                    change=[o[0] for o in parse_v7(raw)["transparent"]["pq_out"][paid:]],
                    received=[list(map(int, coin.split(":"))) for coin in spent["received"].split(",") if coin])
        if case is shielded:
            case["tx"] = raw.hex()
        else:
            case["tx_sha256"] = hashlib.sha256(raw).hexdigest()
    seeds = [(b"\1" * 32, b"\2" * 32)] + [(pick.randbytes(32), pick.randbytes(32)) for _ in range(3)]
    rows = [member_seed_row(network, account, *pair)
            for (network, account), pair in zip([("main", 0), ("test", 0), ("main", 3), ("test", 19)], seeds)]
    vectors = {"published": known["published"], "member_seeds": rows, "spends": cases}
    VECTORS.write_text(json.dumps(vectors, indent=1) + "\n")


def main():
    if sys.argv[1:] == ["--write"]:
        write_vectors()
    vectors = json.loads(VECTORS.read_text())
    check_published(vectors["published"])
    same("member seeds", len(vectors["member_seeds"]), 4)
    for case in vectors["member_seeds"]:
        check_member_seed(case)
    spends = vectors["spends"]
    covered = {(case["from"][1], len(case["from"][2])) for case in spends}
    same("vault shapes", covered, {(k, n) for n in range(2, 11) for k in range(2, n + 1)})
    with ProcessPoolExecutor() as pool:
        list(pool.map(check_spend, spends))
    print(f"ok: {len(spends)} spends from every k of n up to 10, rebuilt byte for byte in Python")


if __name__ == "__main__":
    main()
