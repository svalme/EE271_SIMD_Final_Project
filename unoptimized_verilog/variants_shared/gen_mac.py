#!/usr/bin/env python3
"""Generator for the shared SIMD multiply-accumulate core (see simd-part3-docs/shared-multiplier-design.md).

mac_core computes  acc_next = acc + a*b  for the three PE modes with ONE masked 32x32 array:
  INT32: one 64-bit lane   (acc += a * b)
  INT16: two 32-bit lanes  (acc_lane += a_lane * b_lane)
  INT8 : four 16-bit lanes
Structure: 16 byte products P(i,j) at bit 8(i+j); enable and signedness depend on the mode only;
signed handling by Baugh-Wooley terms (t ^ s) plus a per-mode constant row; one Dadda carry-save tree with
carries killed at the lane boundaries (columns 16, 32, 48); one 64-bit lane-masked final adder.

Everything is built as a gate list. The same list is (1) simulated bit-parallel in Python against the
behavioural reference (the original per-mode expressions) and (2) emitted as SystemVerilog.

Contract: exactly one of is8/is16/is32 must be 1 (the PE wrapper guards invalid mode encodings, like the original PE).

Usage: python3 gen_mac.py [--test-only] [--vectors N]   (writes mac_core.sv and the derived variant files)
"""
import itertools, random, re, sys, os

MODES = ('8', '16', '32')
LANE_W = {'8': 16, '16': 32, '32': 64}
SG = {  # modes in which byte i is the most significant byte of its operand lane (signed)
    i: {m for m in MODES if (m == '8') or (m == '16' and i % 2 == 1) or (m == '32' and i == 3)} for i in range(4)}


def en_set(i, j):
    s = set()
    if True:
        s.add('32')
    if i // 2 == j // 2:
        s.add('16')
    if i == j:
        s.add('8')
    return frozenset(s)


class Net:
    def __init__(self):
        self.gates = []
        self.n = 0
        self.cache = {}

    def new(self, p='n'):
        self.n += 1
        return f'{p}{self.n}'

    def NOT(self, x):
        if x == '0':
            return '1'
        if x == '1':
            return '0'
        k = ('N', x)
        if k not in self.cache:
            o = self.new()
            self.gates.append(('NOT', o, x))
            self.cache[k] = o
        return self.cache[k]

    def AND(self, x, y):
        if x == '0' or y == '0':
            return '0'
        if x == '1':
            return y
        if y == '1':
            return x
        k = ('A',) + tuple(sorted((x, y)))
        if k not in self.cache:
            o = self.new()
            self.gates.append(('AND', o, x, y))
            self.cache[k] = o
        return self.cache[k]

    def OR(self, x, y):
        if x == '1' or y == '1':
            return '1'
        if x == '0':
            return y
        if y == '0':
            return x
        k = ('O',) + tuple(sorted((x, y)))
        if k not in self.cache:
            o = self.new()
            self.gates.append(('OR', o, x, y))
            self.cache[k] = o
        return self.cache[k]

    def XOR(self, x, y):
        if x == '0':
            return y
        if y == '0':
            return x
        if x == '1':
            return self.NOT(y)
        if y == '1':
            return self.NOT(x)
        o = self.new()
        self.gates.append(('XOR', o, x, y))
        return o

    def mode_or(self, ms):
        ms = frozenset(ms)
        if not ms:
            return '0'
        if len(ms) == 3:
            return '1'
        sig = '0'
        for m in sorted(ms):
            sig = self.OR(sig, 'is' + m)
        return sig

    def FA(self, x, y, z):
        s, c = self.new('s'), self.new('c')
        self.gates.append(('FA', s, c, x, y, z))
        return s, c

    def HA(self, x, y):
        s, c = self.new('s'), self.new('c')
        self.gates.append(('HA', s, c, x, y))
        return s, c


def neg_set(i, j, x, y):
    """Modes in which partial-product bit (x of byte i of a) & (y of byte j of b) has a negative weight."""
    if x == 7 and y < 7:
        return SG[i]
    if y == 7 and x < 7:
        return SG[j]
    if x == 7 and y == 7:
        return {m for m in MODES if (m in SG[i]) != (m in SG[j])}
    return set()


def build():
    net = Net()
    cols = [[] for _ in range(64)]
    stats = {}
    # partial products
    for i in range(4):
        for j in range(4):
            en = net.mode_or(en_set(i, j))
            ag = [net.AND(f'a[{8 * i + x}]', en) for x in range(8)]
            for x in range(8):
                for y in range(8):
                    c = 8 * (i + j) + x + y
                    t = net.AND(ag[x], f'b[{8 * j + y}]')
                    s = net.mode_or(neg_set(i, j, x, y))
                    cols[c].append(net.XOR(t, s))
    # constant row (per mode, per lane): minus the sum of the weights of the negated terms in the lane
    K = {}
    for m in MODES:
        W = LANE_W[m]
        acc = {}
        for i in range(4):
            for j in range(4):
                for x in range(8):
                    for y in range(8):
                        if m in neg_set(i, j, x, y):
                            c = 8 * (i + j) + x + y
                            L = (c // W) * W
                            acc[L] = acc.get(L, 0) + (1 << (c - L))
        k = 0
        for L in range(0, 64, W):
            k += ((-acc.get(L, 0)) % (1 << W)) << L
        K[m] = k
    for bit in range(64):
        ms = {m for m in MODES if (K[m] >> bit) & 1}
        sig = net.mode_or(ms)
        if sig != '0':
            cols[bit].append(sig)
    # accumulator row
    for c in range(64):
        cols[c].append(f'acc[{c}]')
    stats['max_height'] = max(len(c) for c in cols)
    stats['pp_bits'] = sum(len(c) for c in cols)
    # lane kills
    kill = {16: net.mode_or({'8'}), 32: net.mode_or({'8', '16'}), 48: net.mode_or({'8'})}
    nkill = {b: net.NOT(k) for b, k in kill.items()}
    # Dadda
    h = stats['max_height']
    seq = [2]
    while seq[-1] < h:
        seq.append(seq[-1] * 3 // 2)
    targets = [d for d in reversed(seq) if d < h]
    stats['levels'] = len(targets)
    nfa = nha = 0
    for d in targets:
        new = [[] for _ in range(64)]
        carries = [[] for _ in range(65)]
        for c in range(64):
            bits = list(cols[c])
            cin = carries[c]
            total = len(bits) + len(cin)
            outs = []
            while total > d:
                if total - d >= 2 and len(bits) >= 3:
                    x, y, z = bits[:3]
                    del bits[:3]
                    s, co = net.FA(x, y, z)
                    nfa += 1
                    total -= 2
                elif len(bits) >= 2:
                    x, y = bits[:2]
                    del bits[:2]
                    s, co = net.HA(x, y)
                    nha += 1
                    total -= 1
                else:
                    raise RuntimeError(f'dadda stuck at column {c}, target {d}')
                outs.append(s)
                if c + 1 in nkill:
                    co = net.AND(co, nkill[c + 1])
                carries[c + 1].append(co)
            new[c] = bits + outs + cin
        cols = new
        assert all(len(c) <= d for c in cols), 'height not reached'
    stats['FA'], stats['HA'] = nfa, nha
    X = [cols[c][0] if len(cols[c]) > 0 else '0' for c in range(64)]
    Y = [cols[c][1] if len(cols[c]) > 1 else '0' for c in range(64)]
    stats['gates'] = len(net.gates)
    return net, X, Y, kill, K, stats


# ---------------------------------------------------------------- bit-parallel simulation
def sgn(v, w):
    return v - (1 << w) if (v >> (w - 1)) & 1 else v


def reference(mode, a, b, acc):
    if mode == '32':
        return (acc + sgn(a, 32) * sgn(b, 32)) % (1 << 64)
    W = 16 if mode == '8' else 32
    n = 64 // W
    sw = W // 2
    out = 0
    for k in range(n):
        al = (a >> (sw * k)) & ((1 << sw) - 1)
        bl = (b >> (sw * k)) & ((1 << sw) - 1)
        cl = (acc >> (W * k)) & ((1 << W) - 1)
        out |= ((cl + sgn(al, sw) * sgn(bl, sw)) % (1 << W)) << (W * k)
    return out


def slice_bits(vals, nbits):
    res = []
    for k in range(nbits):
        bits = ''.join('1' if (v >> k) & 1 else '0' for v in reversed(vals))
        res.append(int(bits, 2))
    return res


def simulate(net, X, Y, kill, mode, A, B, ACC, N):
    ones = (1 << N) - 1
    v = {'0': 0, '1': ones}
    for k, s in enumerate(slice_bits(A, 32)):
        v[f'a[{k}]'] = s
    for k, s in enumerate(slice_bits(B, 32)):
        v[f'b[{k}]'] = s
    for k, s in enumerate(slice_bits(ACC, 64)):
        v[f'acc[{k}]'] = s
    for m in MODES:
        v['is' + m] = ones if m == mode else 0
    for g in net.gates:
        op = g[0]
        if op == 'AND':
            v[g[1]] = v[g[2]] & v[g[3]]
        elif op == 'OR':
            v[g[1]] = v[g[2]] | v[g[3]]
        elif op == 'XOR':
            v[g[1]] = v[g[2]] ^ v[g[3]]
        elif op == 'NOT':
            v[g[1]] = v[g[2]] ^ ones
        elif op == 'FA':
            x, y, z = v[g[3]], v[g[4]], v[g[5]]
            v[g[1]] = x ^ y ^ z
            v[g[2]] = (x & y) | (x & z) | (y & z)
        elif op == 'HA':
            x, y = v[g[3]], v[g[4]]
            v[g[1]] = x ^ y
            v[g[2]] = x & y
    xs = [v[s] for s in X]
    ys = [v[s] for s in Y]
    kv = {b: v[kill[b]] for b in kill}
    # lane-masked final add: ((X & ~H) + (Y & ~H)) ^ ((X ^ Y) & H), H bits 15/31/47 = kill16/32/48
    hb = {15: kv[16], 31: kv[32], 47: kv[48]}
    out = []
    carry = 0
    for c in range(64):
        x, y = xs[c], ys[c]
        h = hb.get(c, 0)
        xm, ym = x & ~h & ones, y & ~h & ones
        s = xm ^ ym ^ carry
        carry = (xm & ym) | (xm & carry) | (ym & carry)
        out.append(s ^ ((x ^ y) & h))
    return out


def run_tests(net, X, Y, kill, nvec):
    import random
    rnd = random.Random(271)
    N = 8192
    specials = [0x00, 0x01, 0x7f, 0x80, 0xff, 0xfe, 0x81, 0x40, 0xc0]
    bad = 0
    total = 0
    for mode in MODES:
        for rep in range(max(1, nvec // N)):
            A, B, ACC = [], [], []
            for n in range(N):
                kind = n % 4
                if kind == 0:   # fully random
                    a, b, acc = rnd.getrandbits(32), rnd.getrandbits(32), rnd.getrandbits(64)
                elif kind == 1:  # special bytes
                    a = sum(rnd.choice(specials) << (8 * k) for k in range(4))
                    b = sum(rnd.choice(specials) << (8 * k) for k in range(4))
                    acc = rnd.getrandbits(64)
                elif kind == 2:  # special bytes and extreme accumulators
                    a = sum(rnd.choice(specials) << (8 * k) for k in range(4))
                    b = sum(rnd.choice(specials) << (8 * k) for k in range(4))
                    acc = rnd.choice([0, (1 << 64) - 1, 1 << 63, (1 << 63) - 1, 0x8000800080008000, 0x7fff7fff7fff7fff,
                                      0xffff0000ffff0000, 0x00008000ffff7fff])
                else:            # random with random byte masks
                    a, b = rnd.getrandbits(32), rnd.getrandbits(32)
                    a &= sum((0xff if rnd.random() < .5 else 0) << (8 * k) for k in range(4))
                    b &= sum((0xff if rnd.random() < .5 else 0) << (8 * k) for k in range(4))
                    acc = rnd.getrandbits(64)
                A.append(a); B.append(b); ACC.append(acc)
            outs = simulate(net, X, Y, kill, mode, A, B, ACC, N)
            exp = slice_bits([reference(mode, A[n], B[n], ACC[n]) for n in range(N)], 64)
            for k in range(64):
                diff = outs[k] ^ exp[k]
                if diff:
                    bad += bin(diff).count('1')
            total += N
        print(f'  mode INT{mode}: {total} cumulative vectors, mismatching bits so far: {bad}')
    return bad


# ---------------------------------------------------------------- SystemVerilog emission
def sv_name(s):
    if s == '0':
        return "1'b0"
    if s == '1':
        return "1'b1"
    return s


def emit(net, X, Y, kill, path):
    L = []
    L.append('// GENERATED by gen_mac.py - do not edit. acc_next = acc + a*b for INT8/INT16/INT32 (one-hot is8/is16/is32).')
    L.append('// One masked 32x32 array: 16 byte products at bit 8(i+j), mode enables and signedness, Baugh-Wooley constant row,')
    L.append('// Dadda tree with carries killed at columns 16/32/48, one 64-bit lane-masked final adder.')
    L.append('module mac_core (')
    L.append('    input  logic [63:0] acc,')
    L.append('    input  logic [31:0] a,')
    L.append('    input  logic [31:0] b,')
    L.append('    input  logic        is8,')
    L.append('    input  logic        is16,')
    L.append('    input  logic        is32,')
    L.append('    output logic [63:0] acc_next')
    L.append(');')
    for g in net.gates:
        op = g[0]
        if op in ('AND', 'OR', 'XOR'):
            sym = {'AND': '&', 'OR': '|', 'XOR': '^'}[op]
            L.append(f'    wire {g[1]} = {sv_name(g[2])} {sym} {sv_name(g[3])};')
        elif op == 'NOT':
            L.append(f'    wire {g[1]} = ~{sv_name(g[2])};')
        elif op == 'FA':
            x, y, z = sv_name(g[3]), sv_name(g[4]), sv_name(g[5])
            L.append(f'    wire {g[1]} = {x} ^ {y} ^ {z};')
            L.append(f'    wire {g[2]} = ({x} & {y}) | ({x} & {z}) | ({y} & {z});')
        elif op == 'HA':
            x, y = sv_name(g[3]), sv_name(g[4])
            L.append(f'    wire {g[1]} = {x} ^ {y};')
            L.append(f'    wire {g[2]} = {x} & {y};')
    L.append('    wire [63:0] row_x, row_y;')
    for c in range(64):
        L.append(f'    assign row_x[{c}] = {sv_name(X[c])};')
        L.append(f'    assign row_y[{c}] = {sv_name(Y[c])};')
    L.append('    // lane boundary masks: bit 15 / 31 / 47 set where the carry into column 16 / 32 / 48 must be dropped')
    L.append(f'    wire [63:0] hmask = {{16\'b0, {sv_name(kill[48])}, 15\'b0, {sv_name(kill[32])}, 15\'b0, {sv_name(kill[16])}, 15\'b0}};')
    L.append('    assign acc_next = ((row_x & ~hmask) + (row_y & ~hmask)) ^ ((row_x ^ row_y) & hmask);')
    L.append('endmodule')
    text = '\n'.join(L) + '\n'
    open(path, 'w').write(text)
    return text


# ---------------------------------------------------------------- derived files (pe_lite variants and the full top)
def derive(here, mac_text):
    top = open(os.path.join(here, 'top.sv')).read()
    s = top.index('module pe_lite')
    e = top.index('endmodule', s) + len('endmodule')
    pe_lite = top[s:e]
    inc = '`include "defines.sv"\n\n'
    # shared-MAC version of pe_lite
    mark = '            // MAC\n'
    ms = pe_lite.index(mark)
    me = pe_lite.index('        end\n    end\n\nendmodule', ms)
    new_mac = ('            // MAC (shared masked array, see mac_core)\n'
               '            else if (pe_inst.opcode == `PE_MAC_OPCODE && pe_inst.value == `PE_MAC_VALUE &&\n'
               '                     (pe_inst.mode == `MODE_INT8 || pe_inst.mode == `MODE_INT16 || pe_inst.mode == `MODE_INT32)) begin\n'
               '                accumulator <= mac_next;\n'
               '            end\n')
    pe_smac = pe_lite[:ms] + new_mac + pe_lite[me:]
    anchor = '    assign acc_out = accumulator;\n'
    inst = (anchor + '\n    logic [`PE_ACCUMULATION_BITWIDTH-1:0] mac_next;\n'
            '    mac_core u_mac (\n'
            '        .acc(accumulator), .a(vector_input), .b(matrix_input),\n'
            '        .is8(pe_inst.mode == `MODE_INT8), .is16(pe_inst.mode == `MODE_INT16), .is32(pe_inst.mode == `MODE_INT32),\n'
            '        .acc_next(mac_next)\n'
            '    );\n')
    assert anchor in pe_smac
    pe_smac = pe_smac.replace(anchor, inst, 1)
    outs = {}
    outs[os.path.join(here, '..', 'synth_pe', 'variants', 'pe_lite_base.sv')] = inc + pe_lite + '\n'
    outs[os.path.join(here, '..', 'synth_pe', 'variants', 'pe_lite_smac.sv')] = inc + pe_smac + '\n\n' + mac_text
    # full top with the shared MAC: pe_lite replaced, mac_core appended
    top_smac = top[:s] + pe_smac + top[e:] + '\n' + mac_text
    outs[os.path.join(here, 'top_smac.sv')] = top_smac
    for p, t in outs.items():
        open(p, 'w').write(t)
        print('wrote', os.path.normpath(p))


if __name__ == '__main__':
    here = os.path.dirname(os.path.abspath(__file__))
    nvec = 16384
    if '--vectors' in sys.argv:
        nvec = int(sys.argv[sys.argv.index('--vectors') + 1])
    net, X, Y, kill, K, stats = build()
    print('stats:', stats)
    print('constants:', {m: hex(K[m]) for m in K})
    bad = run_tests(net, X, Y, kill, nvec)
    if bad:
        print('FAILED: mismatches found, nothing written')
        sys.exit(1)
    print('all vectors match the behavioural reference')
    if '--test-only' in sys.argv:
        sys.exit(0)
    text = emit(net, X, Y, kill, os.path.join(here, 'mac_core.sv'))
    print('wrote', os.path.join(here, 'mac_core.sv'))
    derive(here, text)
