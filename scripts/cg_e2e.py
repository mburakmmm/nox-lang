#!/usr/bin/env python3
# Aşama 4.11a uçtan uca kapı: golden `codegen_cases` + `ownership_cases` fikstürlerini Zig codegen (`noxc build`) ve Nox codegen
# (`noxc-nightly build --codegen nox`) ile derleyip çalıştırır; çıkış kodu + stdout birebir olmalı ve Nox derlemesi Zig'e DÜŞMEMELİ.
# CG_E2E_BACKEND=qbe|llvm iki backend'i ayrı koşar.
# Zig'in reddettiği (kasıtlı `rejected_*`, harici `.o` gerektiren) fikstürler atlanır (ZIGFAIL). Kullanım: python3 scripts/cg_e2e.py [çıktı_dizini]
import sys, subprocess, os, glob, re, tempfile, shutil, atexit
from concurrent.futures import ThreadPoolExecutor
R=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
O=sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix='cg_e2e_')
# Çıktı dizini verilmediyse geçici dizin iş bitince silinir (her koşu ~1400 ikili bırakıyordu; 2026-12-08'de diski doldurdu).
if len(sys.argv) <= 1: atexit.register(shutil.rmtree, O, True)
os.makedirs(O, exist_ok=True)
BK=os.environ.get('CG_E2E_BACKEND', '')  # boş: varsayılan (LLVM); 'qbe' / 'llvm'
BA=['--backend', BK] if BK else []
# CG_E2E_DRIVER=nox: Nox derlemesi bağımsız `noxc-nox build` ile (Aşama 5.1b, köprüsüz sürücü; CG_E2E_NOXC başka bir ikili, ör. bootstrap stage3); varsayılan `noxc-nightly build --codegen nox`.
NEWCMD=[os.environ.get('CG_E2E_NOXC') or R+'/zig-out/bin/noxc-nox','build'] if os.environ.get('CG_E2E_DRIVER','')=='nox' else [R+'/zig-out/bin/noxc-nightly','build','--codegen','nox']
files=sorted(glob.glob(R+'/tests/golden/codegen_cases/*.nox'))+sorted(glob.glob(R+'/tests/golden/ownership_cases/*.nox'))
def run(exe, cwd):
    try:
        p=subprocess.run([exe], cwd=cwd, capture_output=True, timeout=30, stdin=subprocess.DEVNULL)
        return (p.returncode, p.stdout)
    except subprocess.TimeoutExpired:
        return ('timeout', b'')
def one(f):
    b=os.path.basename(f)[:-4]; d=os.path.dirname(f)
    z=subprocess.run([R+'/zig-out/bin/noxc','build']+BA+['-o',O+'/z_'+b,f],cwd=R,capture_output=True,text=True)
    if z.returncode!=0: return 'ZIGFAIL '+b
    n=subprocess.run(NEWCMD+BA+['-o',O+'/n_'+b,f],cwd=R,capture_output=True,text=True)
    if n.returncode!=0: return 'NOXFAIL '+b+' '+(n.stderr.strip().splitlines() or [''])[-1][:150]
    m=re.search(r'cover yet \(([^)]*)\)', n.stderr)
    if m:
        return 'FALLBACK '+b+' '+m.group(1)
    rz=run(O+'/z_'+b,d); rn=run(O+'/n_'+b,d)
    return ('SAME ' if rz==rn else 'DIFF ')+b
with ThreadPoolExecutor(8) as ex:
    res=list(ex.map(one, files))
bad=[r for r in res if not r.startswith(('SAME', 'ZIGFAIL'))]
for r in bad: print(r)
from collections import Counter
c=Counter(r.split()[0] for r in res)
print('cg_e2e:', ' '.join(k+'='+str(v) for k, v in sorted(c.items())), 'backend='+(BK or 'default'), 'driver='+NEWCMD[0].rsplit('/',1)[1], 'rc='+('1' if bad else '0'))
sys.exit(1 if bad else 0)
