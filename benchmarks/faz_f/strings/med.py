import subprocess,statistics as st,sys
bins=sys.argv[1].split(',');reps=int(sys.argv[2]);d={}
for _ in range(reps):
    for b in bins:
        for ln in subprocess.run(['./'+b],capture_output=True,text=True).stdout.splitlines():
            p=ln.split('\t')
            if p[0]=='BENCH': d.setdefault(p[1],{}).setdefault(b,[]).append(float(p[2]))
print('%-28s'%'case'+''.join('%9s'%b for b in bins)+'   nox/best')
for k in sorted(d):
    m={b:st.median(d[k][b]) for b in d[k]}
    others=[m[b] for b in m if b!=bins[0]]
    print('%-28s'%k+''.join('%9.2f'%m.get(b,float('nan')) for b in bins)+'   %.2f'%(m[bins[0]]/min(others) if others else 0))
