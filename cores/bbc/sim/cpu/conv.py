import json,subprocess,sys,os
R=sys.argv[1]; O=sys.argv[2]; N=400     # conv.py <clone of SingleStepTests/65x02> <output folder>
def sh(*a): return subprocess.run(['git','-C',R]+list(a),capture_output=True,check=True).stdout
for s in ('6502','synertek65c02'):
    ls=[l.split() for l in sh('ls-tree','-r','FETCH_HEAD',s+'/v1').decode().splitlines()]
    out=O+'/vec_%s'%s; os.makedirs(out,exist_ok=True)
    for i in range(0,len(ls),16):
        part=ls[i:i+16]
        for m,t,h,p in part:
            f=out+'/'+os.path.basename(p).replace('.json','.txt')
            if os.path.exists(f): continue
            d=json.loads(sh('cat-file','blob',h))
            with open(f+'.tmp','w') as o:
                for x in d[:N]:
                    a,b=x['initial'],x['final']
                    w=[a[k] for k in ('pc','s','a','x','y','p')]+[len(a['ram'])]+[v for r in a['ram'] for v in r]
                    w+=[b[k] for k in ('pc','s','a','x','y','p')]+[len(b['ram'])]+[v for r in b['ram'] for v in r]
                    w+=[len(x['cycles'])]+[v for c in x['cycles'] for v in (c[0],c[1],int(c[2]=='write'))]
                    o.write(' '.join(map(str,w))+'\n')
            os.rename(f+'.tmp',f)
    print(s,'done',flush=True)
