# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Run the palim_f82c206 bench and its negative controls with Icarus Verilog.

The bench (sim/f82c206_tb.sv) is self-checking. A negative control copies the
sources, breaks one rule (sim/f82c206_controls.json) and passes only when the
bench fails with the expected line. Simulation only: no synthesis, fit or
timing, no hardware.
"""
import argparse,concurrent.futures,datetime,hashlib,json,os,shutil,subprocess,time
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
BENCH='sim/f82c206_tb.sv';CONTROLS='sim/f82c206_controls.json';FILELIST='rtl/f82c206.f'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def tools(a):
 env=dict(os.environ)
 if a.iverilog_root:
  b=a.iverilog_root.resolve();b=b/'bin' if (b/'bin').is_dir() else b
  env['PATH']=str(b)+os.pathsep+env['PATH']
 iv=shutil.which('iverilog',path=env['PATH']);vvp=shutil.which('vvp',path=env['PATH'])
 return env,iv,vvp
def run_one(name,control,out,env,iv,vvp):
 rtl=(ROOT/FILELIST).read_text().split();names=rtl+[BENCH,CONTROLS,FILELIST,'tools/run_f82c206_tests.py']
 d=out/name;d.mkdir()
 r={'run':name,'negative':control is not None,'source_sha256':{},'compiled_source_sha256':{},'steps':[],'passed':False}
 for n in names:
  q=Path(n)
  if q.is_absolute() or '..' in q.parts:raise ValueError('non-relative source path')
  src=ROOT/q;dst=d/'source'/q;dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(src.read_bytes());r['source_sha256'][n]=sha(src)
 if control:
  q=d/'source'/control['path'];s=q.read_text();assert s.count(control['old'])==1,name
  q.write_text(s.replace(control['old'],control['new']),newline='\n')
 r['compiled_source_sha256']={n:sha(d/'source'/n) for n in names}
 steps=[('compile',[iv,'-g2012','-o','bench.vvp','-s','f82c206_tb',*['source/'+n for n in rtl],'source/'+BENCH]),
        ('simulate',[vvp,'-n','bench.vvp'])]
 for stage,cmd in steps:
  start=time.monotonic();p=subprocess.run(cmd,cwd=d,env=env,capture_output=True,timeout=3600)
  log=d/(stage+'.log');log.write_bytes(p.stdout+p.stderr)
  r['steps'].append({'name':stage,'exit':p.returncode,'seconds':round(time.monotonic()-start,1),'log_sha256':sha(log)})
  if p.returncode and stage=='compile':break
 text=(d/'simulate.log').read_text(errors='replace') if (d/'simulate.log').exists() else ''
 sim_exit=r['steps'][-1]['exit'] if r['steps'][-1]['name']=='simulate' else None
 summary=[l for l in text.splitlines() if l.startswith('SUMMARY:')]
 r['summary']=summary[-1] if summary else None
 r['failed_checks']=[l for l in text.splitlines() if l.startswith('FAIL:')]
 if control:r['passed']=sim_exit not in (None,0) and control['expected'] in text
 else:r['passed']=sim_exit==0 and bool(summary) and summary[-1].endswith(', 0 failures')
 (d/'result.json').write_text(json.dumps(r,indent=2)+'\n',encoding='utf-8')
 return r
def main():
 controls=json.loads((ROOT/CONTROLS).read_text())['controls']
 p=argparse.ArgumentParser(description=__doc__)
 p.add_argument('--all',action='store_true',help='the bench and every negative control')
 p.add_argument('--negative',action='append',choices=list(controls))
 p.add_argument('--output',type=Path);p.add_argument('--iverilog-root',type=Path);p.add_argument('--jobs',type=int,default=4)
 a=p.parse_args();env,iv,vvp=tools(a)
 if not iv or not vvp:p.error('install Icarus Verilog 12 or later or supply --iverilog-root')
 runs=[('bench',None)] if not a.negative else []
 if a.all:runs+=[(n,c) for n,c in controls.items()]
 elif a.negative:runs+=[(n,controls[n]) for n in a.negative]
 out=(a.output or ROOT/'build'/('f82c206-'+datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S'))).resolve()
 if out.exists() or not out.is_relative_to((ROOT/'build').resolve()):p.error('new output inside component build/ required')
 out.mkdir(parents=True)
 version=subprocess.run([iv,'-V'],env=env,capture_output=True,text=True).stdout.splitlines()[0]
 summary={'schema':'palimbit-component-tests-v1','component':'palim_f82c206','simulator':version,'passed':True,
          'physical_hardware_validated':False,'firmware_used':False,'runs':[]}
 with concurrent.futures.ThreadPoolExecutor(max_workers=max(1,a.jobs)) as ex:
  for r in ex.map(lambda nc:run_one(nc[0],nc[1],out,env,iv,vvp),runs):
   summary['runs'].append({'run':r['run'],'negative':r['negative'],'passed':r['passed'],'summary':r['summary'],
                           'failed_checks':r['failed_checks'] if r['negative'] else r['failed_checks'][:20],
                           'result_sha256':sha(out/r['run']/'result.json')})
   summary['passed']&=r['passed'];print(json.dumps({'run':r['run'],'passed':r['passed'],'summary':r['summary']}),flush=True)
 (out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8');return int(not summary['passed'])
if __name__=='__main__':raise SystemExit(main())
