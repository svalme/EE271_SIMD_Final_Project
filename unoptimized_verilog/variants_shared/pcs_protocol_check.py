#!/usr/bin/env python3
"""Instruction-level check of the carry-save accumulator protocol used by top_cs.sv (no Verilog tools needed).

Reference: the original accumulator (one 64-bit register; modes reinterpret its bits as lanes).
Carry-save model: sum S and carry C, a dirty flag and cs_mode (mode of the carry-save state), exactly the rules of ser_sequencer:
  MAC  : if dirty and mode != cs_mode -> resolve first (S = S + C with the lane kills of cs_mode, C = 0), then
         (S, C) <- 3:2 compression of (S, C, product) with carries into the lane boundaries of the mode dropped; dirty = 1; cs_mode = mode
  CLR  : S = C = 0, dirty = 0          PASS : S = lane-extended vector, C = 0, dirty = 0
  RND  : acc = resolve(S, C, cs_mode) -> rounding function in the instruction's mode -> S = result, C = 0, dirty = 0
  OUT  : acc = resolve(S, C, cs_mode) -> clamp view in the instruction's mode (state unchanged)
After every instruction the resolved value must equal the reference accumulator, and every OUT/RND view must match.
RND is checked with a stand-in lane-wise arithmetic shift (the real RND logic is unchanged by this protocol and is covered by the system tests).
"""
import random, sys

M64 = (1 << 64) - 1
W = {'8': 16, '16': 32, '32': 64}          # accumulator lane width per mode
IW = {'8': 8, '16': 16, '32': 32}          # operand lane width per mode


def sgn(v, w):
    return v - (1 << w) if (v >> (w - 1)) & 1 else v


def lanes(x, w):
    return [(x >> (w * k)) & ((1 << w) - 1) for k in range(64 // w)]


def join(ls, w):
    r = 0
    for k, v in enumerate(ls):
        r |= (v & ((1 << w) - 1)) << (w * k)
    return r


def product(mode, a, b):
    """per-lane products assembled into 64 bits (what the PE's multipliers deliver)"""
    iw, w = IW[mode], W[mode]
    al, bl = lanes(a, iw) if mode != '32' else [a], lanes(b, iw) if mode != '32' else [b]
    return join([(sgn(x, iw) * sgn(y, iw)) % (1 << w) for x, y in zip(al, bl)], w)


def ref_mac(mode, a, b, acc):
    w = W[mode]
    p = lanes(product(mode, a, b), w)
    return join([(x + y) % (1 << w) for x, y in zip(lanes(acc, w), p)], w)


def ref_pass(mode, vec):
    iw, w = IW[mode], W[mode]
    vl = lanes(vec, iw) if mode != '32' else [vec]
    return join([sgn(v, iw) % (1 << w) for v in vl], w)


def rnd_stand_in(mode, s, acc):
    w = W[mode]
    return join([(sgn(x, w) >> min(s, w - 1)) % (1 << w) for x in lanes(acc, w)], w)


def out_view(mode, acc):
    w = W[mode]
    ow = w // 2
    lo, hi = -(1 << (ow - 1)), (1 << (ow - 1)) - 1
    return tuple(max(lo, min(hi, sgn(x, w))) for x in lanes(acc, w))


KILL = {'8': (16, 32, 48), '16': (32,), '32': ()}
HMASK = {'8': 0x8000800080008000, '16': 0x8000000080000000, '32': 0x8000000000000000}


def csa(S, C, P, mode):
    """partial carry-save: four 16-bit segment adds; the carry out of segment k is kept (bits 16, 32, 48 of C) and added into
    segment k+1 in the next cycle; carries across lane boundaries of the mode are dropped (INT8: 16, 32, 48; INT16: 32)"""
    a0 = (S & 0xffff) + (P & 0xffff)
    a1 = ((S >> 16) & 0xffff) + ((P >> 16) & 0xffff) + ((C >> 16) & 1)
    a2 = ((S >> 32) & 0xffff) + ((P >> 32) & 0xffff) + ((C >> 32) & 1)
    a3 = ((S >> 48) & 0xffff) + ((P >> 48) & 0xffff) + ((C >> 48) & 1)
    S2 = ((a3 & 0xffff) << 48) | ((a2 & 0xffff) << 32) | ((a1 & 0xffff) << 16) | (a0 & 0xffff)
    keep16, keep32, keep48 = (mode != '8'), (mode == '32'), (mode != '8')
    C2 = (((a0 >> 16) & 1 & keep16) << 16) | (((a1 >> 16) & 1 & keep32) << 32) | (((a2 >> 16) & 1 & keep48) << 48)
    return S2, C2


def resolve(S, C, mode):
    H = HMASK[mode]
    swar = ((((S & ~H) & M64) + ((C & ~H) & M64)) & M64) ^ ((S ^ C) & H)
    # naive lane-wise check
    w = W[mode]
    naive = join([(x + y) % (1 << w) for x, y in zip(lanes(S, w), lanes(C, w))], w)
    assert swar == naive, (hex(S), hex(C), mode, hex(swar), hex(naive))
    return naive


def run(n, seed):
    rnd = random.Random(seed)
    acc = 0
    S = C = 0
    dirty = False
    cs_mode = '8'
    inserted = 0
    specials = [0, 1, 0x7f, 0x80, 0xff, 0x7fff, 0x8000, 0xffff, 0x7fffffff, 0x80000000, 0xffffffff]
    for i in range(n):
        mode = rnd.choice('8 16 32'.split())
        kind = rnd.choices(['MAC', 'CLR', 'PASS', 'RND', 'OUT'], [60, 5, 5, 15, 15])[0]
        # bias toward repeating the previous mode so that long accumulations also occur
        if rnd.random() < 0.6:
            mode = cs_mode
        if kind == 'MAC':
            a = rnd.getrandbits(32) if rnd.random() < .5 else sum(rnd.choice(specials[:6]) << (8 * k) for k in range(4)) & 0xffffffff
            b = rnd.getrandbits(32) if rnd.random() < .5 else sum(rnd.choice(specials[:6]) << (8 * k) for k in range(4)) & 0xffffffff
            acc = ref_mac(mode, a, b, acc)
            if dirty and mode != cs_mode:
                S, C, dirty = resolve(S, C, cs_mode), 0, False
                inserted += 1
            S, C = csa(S, C, product(mode, a, b), mode)
            dirty, cs_mode = True, mode
        elif kind == 'CLR':
            acc, S, C, dirty = 0, 0, 0, False
        elif kind == 'PASS':
            v = rnd.getrandbits(32)
            acc = ref_pass(mode, v)
            S, C, dirty = ref_pass(mode, v), 0, False
        elif kind == 'RND':
            s = rnd.randrange(0, 32)
            r = resolve(S, C, cs_mode)
            assert r == acc, ('RND input mismatch', i)
            acc = rnd_stand_in(mode, s, acc)
            S, C, dirty = rnd_stand_in(mode, s, r), 0, False
        else:  # OUT
            r = resolve(S, C, cs_mode)
            assert r == acc, ('OUT input mismatch', i)
            assert out_view(mode, r) == out_view(mode, acc)
        assert resolve(S, C, cs_mode) == acc, ('state mismatch after', kind, mode, i)
    return inserted


if __name__ == '__main__':
    total = 0
    for seed in range(20):
        total += run(20000, seed)
    print('partial carry-save protocol: 400,000 random instructions match the reference accumulator;', total, 'mode-change resolves inserted')
