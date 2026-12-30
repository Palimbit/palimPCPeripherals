# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Lint the synthesizable RTL with Verilator -Wall; any warning fails.

Every module listed in rtl/all.f is linted as a top, and those of EXTRA again
with the parameters given there. The only waivers are the
commented lint_off regions in the RTL itself. Test benches under sim/ are not
linted. Lint is a source-quality check, not functional, timing or hardware
qualification.
"""
import argparse,json,os,shutil,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
EXTRA=[('palim_pic8259_core',{'CASCADE':1})]
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--verilator-root',type=Path)
    a=p.parse_args();env=dict(os.environ)
    if os.name=='nt':
        bins=[str(q) for q in [Path('C:/msys64/ucrt64/bin'),Path('C:/msys64/usr/bin')] if q.is_dir()]
        env['PATH']=';'.join(bins+[env['PATH']])
    if a.verilator_root:
        vl=a.verilator_root.resolve()
        binary=next((q for q in [vl/'bin/verilator_bin.exe',vl/'bin/verilator_bin',vl/'bin/verilator'] if q.is_file()),None)
        if not binary:p.error('no Verilator executable in --verilator-root/bin')
        env['VERILATOR_ROOT']=(vl/'share/verilator' if (vl/'share/verilator/include').is_dir() else vl).as_posix()
    else:binary=shutil.which('verilator_bin',path=env['PATH']) or shutil.which('verilator',path=env['PATH'])
    if not binary:p.error('install Verilator or supply --verilator-root')
    version=subprocess.run([str(binary),'--version'],cwd=ROOT,env=env,capture_output=True,text=True,check=True).stdout.strip()
    tops=[Path(line).stem for line in (ROOT/'rtl/all.f').read_text().split()];failures={}
    for top,parameters in [(top,{}) for top in tops]+EXTRA:
        name=top+''.join(' %s=%s'%item for item in parameters.items())
        done=subprocess.run([str(binary),'--lint-only','-Wall','--top-module',top,*['-G%s=%s'%item for item in parameters.items()],'-f','rtl/all.f'],
                            cwd=ROOT,env=env,capture_output=True,text=True)
        messages=[line for line in (done.stdout+done.stderr).splitlines() if line.startswith('%')]
        if done.returncode or messages:failures[name]=messages or ['exit '+str(done.returncode)]
    print(json.dumps({'passed':not failures,'verilator':version,'tops':tops,'parameterised':[[top,parameters] for top,parameters in EXTRA],'failures':failures},indent=1 if failures else None))
    return int(bool(failures))
if __name__=='__main__':raise SystemExit(main())
