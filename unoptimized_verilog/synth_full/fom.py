#!/usr/bin/env python3
"""FoM calculator for the synthesis runs.

  python3 fom.py runs/<name> [--cycles N]       one run: reads runs/<name>/results.txt (and compile.log to recognize the design)
  python3 fom.py --all [--md]                   every run under runs/, sorted by FoM (--md prints a markdown table)
  python3 fom.py --area A --power P --period T --cycles C
                                                explicit numbers: area in um2, power in mW (switching + leakage), period in ns, cycle sum

FoM = (cycle sum x period)^2.3 x area x power x 1e-15; a run is valid only if its slack line says MET.
Power = Switching + Leakage from the `Total` line of results.txt (columns: internal uW, switching uW, leakage nW, total uW).
Cycle sums (sum of the int8, int16 and int32 equivalence tests) used when --cycles is not given, by recognized design and PE count:
  original / two-step RND PE : 16 -> 29,032, 32 -> 14,516 (assumed, not simulated)
  shared rare-op unit        : 16 -> 29,512, 86 -> 5,553, 128 -> 3,710
  carry-save v1, v2          : 16 -> 29,582, 86 -> 5,584
  carry-save v3 to v6, v8    : 16 -> 29,586, 86 -> 5,588
"""
import argparse, math, os, re, sys

CYCLES = {
    'original': {16: 29032, 32: 14516},
    'shared rare-op': {16: 29512, 86: 5553, 128: 3710},
    'carry-save v1': {16: 29582, 86: 5584},
    'carry-save v2': {16: 29582, 86: 5584},
    'v3': {16: 29586, 86: 5588}, 'v4': {16: 29586, 86: 5588}, 'v5': {16: 29586, 86: 5588},
    'v6': {16: 29586, 86: 5588}, 'v8': {16: 29586, 86: 5588},
    'nwb_abce': {16: 29541, 86: 5582, 128: 3739},   # adopted design (partner's NWB with A, B, C, E): cycle sums from variants_cs/validation/e_cycles.tsv
}


def fom(cycles, period, area, power):
    return (cycles * period) ** 2.3 * area * power * 1e-15


def count(text, word):
    return len(re.findall(re.escape(word), text))


def detect_design(logtext):
    if logtext is None:
        return 'unknown'
    if count(logtext, 'cs_e_control_bank') or count(logtext, 'NWB_ABCE'):
        return 'nwb_abce'
    if count(logtext, 'mac_core'):
        return 'shared multiplier array (rejected design)'
    if count(logtext, 'pe_lite_pcs'):
        return 'v8'
    if count(logtext, 'pe_inst_valid_nxt'):
        return 'v6'
    if count(logtext, 'ser_sel_nxt'):
        return 'v5'
    if count(logtext, 'pe_mode_oh_nxt'):
        return 'v4'
    if count(logtext, 'pe_op_oh'):
        return 'v3'
    if count(logtext, 'pe_mode_oh'):
        return 'carry-save v2'
    if count(logtext, 'pe_lite_cs'):
        return 'carry-save v1'
    if count(logtext, 'rare_unit'):
        return 'shared rare-op'
    return 'original'


def to_mw(value, unit):
    return float(value) * {'W': 1e3, 'mW': 1.0, 'uW': 1e-3, 'nW': 1e-6}[unit]


def parse_partner_results(lines):
    """results.txt written by the adopted flow (unoptimized_verilog/synth: make synthesize): run_config lines, area, power, precise_slack."""
    out = {}
    for ln in lines:
        m = re.search(r'\bPE_COUNT=(\d+)', ln)
        if m: out['pe'] = int(m.group(1))
        m = re.search(r'\bCLK_PERIOD=([0-9.]+)', ln)
        if m: out['period'] = float(m.group(1))
        if 'Total cell area' in ln: out['area'] = float(ln.split()[-1])
        m = re.search(r'Net Switching Power\s*=\s*([0-9.eE+-]+)\s*(W|mW|uW|nW)', ln)
        if m: out['sw'] = to_mw(m.group(1), m.group(2))
        m = re.search(r'Cell Leakage Power\s*=\s*([0-9.eE+-]+)\s*(W|mW|uW|nW)', ln)
        if m: out['lk'] = to_mw(m.group(1), m.group(2))
        m = re.match(r'max=([-0-9.eE+]+)', ln)
        if m: out['slack'] = float(m.group(1)); out['met'] = out['slack'] >= 0
        if 'Number of sequential cells' in ln: out['flops'] = int(ln.split()[-1])
    return out


def parse_results(path):
    lines = open(path).read().splitlines()
    if any(l.startswith('ARCHITECTURE=') for l in lines):
        return parse_partner_results(lines)
    out = {}
    m = re.search(r'pe_count=(\d+)', lines[0]); out['pe'] = int(m.group(1)) if m else None
    m = re.search(r'period=([0-9.]+)', lines[0]); out['period'] = float(m.group(1)) if m else None
    for ln in lines:
        t = ln.split()
        if ln.lstrip().startswith('slack'):
            out['met'] = '(MET' in ln
            out['slack'] = float(t[-1])
        elif t and t[0] == 'Total' and 'uW' in ln and 'Dynamic' not in ln:
            out['sw'] = float(t[3]) / 1000.0
            out['lk'] = float(t[5]) / 1.0e6
        elif 'Total cell area' in ln:
            out['area'] = float(t[-1])
        elif 'Number of sequential cells' in ln:
            out['flops'] = int(t[-1])
    return out


def analyze(run_dir, cycles=None):
    res = os.path.join(run_dir, 'results.txt')
    if not os.path.isfile(res):
        return None
    r = parse_results(res)
    log = os.path.join(run_dir, 'compile.log')
    r['design'] = detect_design(open(log, errors='ignore').read() if os.path.isfile(log) else None)
    r['name'] = os.path.basename(os.path.normpath(run_dir))
    r['power'] = r['sw'] + r['lk']
    r['cycles'] = cycles or CYCLES.get(r['design'], {}).get(r['pe'])
    r['fom'] = fom(r['cycles'], r['period'], r['area'], r['power']) if r['cycles'] else None
    return r


def line(r):
    f = f"{r['fom']:.1f}" if r['fom'] is not None else 'n/a (give --cycles)'
    return (f"{r['name']}: {r['design']}, {r['pe']} PEs, {r['period']} ns, slack {r['slack']:+.4f} ({'MET' if r['met'] else 'VIOLATED'}), "
            f"area {r['area']:,.0f} um2, power {r['sw']:.2f} + {r['lk']:.3f} = {r['power']:.2f} mW, cycles {r['cycles']}, FoM {f}"
            f"{'  (valid)' if r['met'] and r['fom'] else '  (timing NOT met: not valid)' if r['fom'] else ''}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('run', nargs='?')
    ap.add_argument('--all', action='store_true')
    ap.add_argument('--md', action='store_true')
    ap.add_argument('--cycles', type=int)
    ap.add_argument('--area', type=float)
    ap.add_argument('--power', type=float)
    ap.add_argument('--period', type=float)
    a = ap.parse_args()
    if a.area is not None:
        if None in (a.power, a.period, a.cycles):
            sys.exit('--area needs --power, --period and --cycles')
        print(f"FoM = {fom(a.cycles, a.period, a.area, a.power):.2f}")
        return
    if a.all:
        base = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'runs')
        rs = [analyze(os.path.join(base, d)) for d in sorted(os.listdir(base))]
        rs = [r for r in rs if r]
        rs.sort(key=lambda r: (r['fom'] is None, not r['met'], r['fom'] or 0))
        if a.md:
            print('| Run | Design | PEs | Period (ns) | Slack | Area (um2) | Power (mW) | Cycles | FoM | Valid |\n|---|---|---|---|---|---|---|---|---|---|')
            for r in rs:
                print(f"| `{r['name']}` | {r['design']} | {r['pe']} | {r['period']} | {r['slack']:+.4f} | {r['area']:,.0f} | {r['power']:.1f} | {r['cycles'] or '-'} | "
                      f"{('%.1f' % r['fom']) if r['fom'] else '-'} | {'yes' if r['met'] else 'no'} |")
        else:
            for r in rs:
                print(line(r))
        return
    if not a.run:
        ap.print_help()
        return
    r = analyze(a.run, a.cycles)
    if r is None:
        sys.exit(f'{a.run}/results.txt not found (run not finished?)')
    print(line(r))


if __name__ == '__main__':
    main()
