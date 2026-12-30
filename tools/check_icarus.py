# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Elaborate every module of rtl/all.f with Icarus Verilog.

Consumers simulate these modules with Icarus, so each one has to elaborate
there. An elaboration check only: it runs no test.
"""
import argparse,json,os,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--iverilog',help='path of the iverilog executable')
    a=p.parse_args();binary=a.iverilog or shutil.which('iverilog')
    if not binary:p.error('install Icarus Verilog or supply --iverilog')
    tops=[Path(line).stem for line in (ROOT/'rtl/all.f').read_text().split()];failures={}
    for top in tops:
        done=subprocess.run([str(binary),'-g2012','-t','null','-s',top,'-f','rtl/all.f'],cwd=ROOT,env=dict(os.environ),capture_output=True,text=True)
        if done.returncode:failures[top]=(done.stdout+done.stderr).splitlines()[:5]
    print(json.dumps({'passed':not failures,'tops':len(tops),'failures':failures},indent=1 if failures else None))
    return int(bool(failures))
if __name__=='__main__':raise SystemExit(main())
