#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Fit one module alone with Quartus and report its size and clock rate.

    python tools/fit_module.py OUTPUT --top MODULE --file rtl/chips/x.sv [--file ...]
        [--clock clk] [--mhz 48] [--seed 1] [--map-only] [--lock DIRECTORY] [--set NAME=VALUE]

Every port but the clock is a virtual pin, so the numbers are those of the
module: logic elements, registers, M9K blocks, multipliers and Fmax of the
slow 85 C model. The device and the synthesis settings are those of the SiDi
cores (EP4CE22F17C8, area). --lock is a directory taken with mkdir while
Quartus runs, to share the machine with other builds; with it the script also
waits for 8 GB of free memory. db/ and incremental_db/ are deleted at the
end. Synthesis, fit and static timing only; nothing touches hardware.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SETTINGS = '''FAMILY "Cyclone IV E"
DEVICE EP4CE22F17C8
PROJECT_OUTPUT_DIRECTORY reports
VERILOG_MACRO "SYNTHESIS=1"
VERILOG_INPUT_VERSION SYSTEMVERILOG_2005
OPTIMIZATION_MODE "AGGRESSIVE AREA"
OPTIMIZATION_TECHNIQUE AREA
CYCLONEII_OPTIMIZATION_TECHNIQUE AREA
AUTO_RESOURCE_SHARING ON
MUX_RESTRUCTURE ON
ALLOW_POWER_UP_DONT_CARE ON
REMOVE_DUPLICATE_REGISTERS ON
PHYSICAL_SYNTHESIS_REGISTER_DUPLICATION OFF
STATE_MACHINE_PROCESSING "MINIMAL BITS"
'''


def free_gb():
    o = subprocess.run(['powershell', '-NoProfile', '-c', '(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory'],
                       capture_output=True, text=True).stdout.strip()
    return int(o) / 1048576 if o.isdigit() else 99


def alive(pid):
    o = subprocess.run(['tasklist', '/FI', f'PID eq {pid}', '/NH'], capture_output=True, text=True).stdout
    return str(pid) in o


def take(lock, tag):
    while True:
        try:
            lock.mkdir()
            break
        except FileExistsError:
            try:
                if not alive(int((lock / 'pid').read_text().split()[0])):
                    shutil.rmtree(lock, ignore_errors=True)
                    continue
            except (OSError, ValueError):
                if time.time() - lock.stat().st_mtime > 60:
                    shutil.rmtree(lock, ignore_errors=True)
                    continue
            time.sleep(10)
    (lock / 'pid').write_text(f'{os.getpid()} {tag}\n')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('output', type=Path)
    ap.add_argument('--top', required=True)
    ap.add_argument('--file', action='append', required=True, type=Path)
    ap.add_argument('--clock', default='clk')
    ap.add_argument('--mhz', type=float, default=48.0)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--map-only', action='store_true')
    ap.add_argument('--lock', type=Path)
    ap.add_argument('--quartus-bin', type=Path, default=os.environ.get('PALIM_QUARTUS_BIN'))
    ap.add_argument('--set', action='append', default=[], metavar='NAME=VALUE')
    ap.add_argument('--qsf', action='append', default=[], metavar='LINE')
    a = ap.parse_args()
    if a.seed == 2:
        sys.exit('seed 2 is not used')
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    name = a.top
    q = ['set_global_assignment -name ' + x for x in SETTINGS.splitlines()]
    q += [f'set_global_assignment -name TOP_LEVEL_ENTITY {name}', f'set_global_assignment -name SEED {a.seed}',
          'set_global_assignment -name NUM_PARALLEL_PROCESSORS 4']
    dirs = []
    for f in a.file:
        f = f.resolve()
        if f.parent not in dirs:
            dirs.append(f.parent)
        kind = 'SYSTEMVERILOG_FILE' if f.suffix == '.sv' else 'VERILOG_FILE'
        q.append(f'set_global_assignment -name {kind} "{f.as_posix()}"')
    q += [f'set_global_assignment -name SEARCH_PATH "{d.as_posix()}"' for d in dirs]
    q += [f'set_parameter -name {x.split("=")[0]} {x.split("=")[1]}' for x in a.set] + a.qsf
    q += ['set_global_assignment -name SDC_FILE module.sdc',
          'set_instance_assignment -name VIRTUAL_PIN ON -to *',
          f'set_instance_assignment -name VIRTUAL_PIN OFF -to {a.clock}']
    (out / f'{name}.qsf').write_text('\n'.join(q) + '\n')
    (out / f'{name}.qpf').write_text(f'PROJECT_REVISION = "{name}"\n')
    (out / 'module.sdc').write_text(f'create_clock -name {a.clock} -period {1000 / a.mhz:.3f} [get_ports {a.clock}]\n'
                                    'derive_clock_uncertainty\n')
    exe = '.exe' if os.name == 'nt' else ''
    if a.lock:
        take(a.lock, name)
    code = 0
    try:
        while a.lock and free_gb() < 8:
            time.sleep(20)
        for step in ['map'] + ([] if a.map_only else ['fit', 'sta']):
            tool = f'quartus_{step}{exe}'
            t0 = time.time()
            with open(out / f'{step}.log', 'w') as log:
                code = subprocess.run([str(a.quartus_bin / tool) if a.quartus_bin else tool, name], cwd=out,
                                      stdout=log, stderr=subprocess.STDOUT).returncode
            print(f'{step}: exit {code}, {time.time() - t0:.0f} s', flush=True)
            if code:
                text = (out / f'{step}.log').read_text(errors='replace')
                print('\n'.join([x[:300] for x in text.splitlines() if x.startswith('Error')][:12]))
                break
        for d in ('db', 'incremental_db'):
            shutil.rmtree(out / d, ignore_errors=True)
    finally:
        if a.lock:
            shutil.rmtree(a.lock, ignore_errors=True)
    if code:
        sys.exit(code)
    rep = out / 'reports'
    for kind in (['map'] if a.map_only else ['map', 'fit']):
        s = (rep / f'{name}.{kind}.summary').read_text()
        print(kind + ': ' + '; '.join(x.strip() for x in s.splitlines()
                                      if re.search('logic elements|registers|memory bits|Multiplier|combinational', x)))
    if not a.map_only:
        t = (rep / f'{name}.fit.rpt').read_text(errors='replace')
        m = re.search(r'; M9Ks\s*;\s*([\d,]+ / [\d,]+)', t)
        print('M9K', m.group(1) if m else '?')
        sta = (rep / f'{name}.sta.rpt').read_text(errors='replace')
        for model in ('Slow 1200mV 85C Model', 'Slow 1200mV 0C Model'):
            m = re.search(r'; ' + re.escape(model) + r' Fmax Summary.*?;\s*([\d.]+) MHz', sta, re.S)
            print(model, 'Fmax', m.group(1) + ' MHz' if m else '?')
        for l in (rep / f'{name}.sta.summary').read_text().splitlines():
            if l.startswith('Type') or l.startswith('Slack'):
                print(l.strip())


if __name__ == '__main__':
    main()
