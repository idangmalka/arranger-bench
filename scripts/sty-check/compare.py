"""Checks what the app wrote against the plan, with this reader only: python3 -I compare.py BANKS PLAN.jsonl RESULTS"""
import sys,os,glob,json,re
from collections import Counter,defaultdict
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import styread as S
from plan import mark,MARK
KEEP={1,2,10,11,16,64,71,74,80,81}
def P(m): r=m.split('cv'); return MARK.index(r[0]),int(r[1])-1
def seq(s,a,t):
    """every event of a track in file order: (tick, code, data...), the looped ones too"""
    r=[]
    for f,e,i in a.plays:
        if a.pairs[i][1]!=t: continue
        p=s.phrases[a.slots[i]-1]
        for x in range(f,e,p.len or 1<<30): r+=[(x+q[0],q[1])+tuple(q[3]) for q in p.ev if q[1]!=9]
    return r
def phr(s,a,t): return [(f,e,s.phrases[a.slots[i]-1].tag,s.phrases[a.slots[i]-1].raw) for f,e,i in a.plays if a.pairs[i][1]==t]
def tails(s,a,t): return {s.phrases[a.slots[i]-1].tail for i in range(len(a.slots)) if a.pairs[i][1]==t}
def kinds(a,t): return {k for k,x in a.pairs if x==t}
def cut(notes,L):
    r=[]
    for n in notes:
        if n[0]>=L: continue
        e=min(n[0]+n[3],L-1);r.append((n[0],n[1],n[2],max(0,e-n[0]),n[4]))
    return r
def overlap(a,b): return a[1]==b[1] and a[4]==b[4]

def left(c):
    b=[x[2:4] for x in c if x[1]==6];p=[x[3] for x in c if x[1:3]==(3,64)]
    return bool(b and b[-1]!=(0,64) or p and p[-1]>=64)

def letgo(c,L):
    """what must be added at the end of a shorter section: a bend or pedal still on there, whose own release lies past the end"""
    r=[];b=[x for x in c if x[1]==6];p=[x for x in c if x[1:3]==(3,64)]
    for z,on,off in((b,lambda x:x[2:4]!=(0,64),(6,0,64)),(p,lambda x:x[3]>=64,(3,64,0))):
        i=[x for x in z if x[0]<L]
        if i and on(i[-1]) and len(i)<len(z): r.append((L-1,)+off)
    return r

def check(job,log,o,B,stats):
    """o: original Style, B: written bank -> list of (kind of difference, detail)"""
    D=[];add=lambda k,*x:D.append((k,' '.join(map(str,x))))
    if B.bad: add('container',B.bad[:3])
    if len(B.styles)!=1 or len(B.res)!=2: add('container','%d styles'%len(B.styles));return D
    n=B.styles[0]
    if n.elements is None: add('unreadable',n.bad);return D
    if n.key!=o.key: add('position',n.key)
    for x in n.bad:
        if x not in o.bad: add('structure',x)
    ops=job['ops'];notes=log['notes'];text=' '.join(notes)
    tempo=[p['bpm'] for p in ops if p['op']=='tempo'];name=[p['name'] for p in ops if p['op']=='name']
    # names, table entries, settings, tempo
    want=o.name
    if name: want=name[-1].encode()[:16].strip()
    for a,b,w in((o.fields,n.fields,'style entry'),(o.setfields,n.setfields,'settings entry')):
        for k in set(a)|set(b):
            if k==2:
                w2=want if name and a[2].split(b'\0')[0]==o.name else a[2].split(b'\0')[0]
                if b[2].split(b'\0')[0]!=w2 or len(a[2])!=len(b[2]) or not name and a[2]!=b[2]: add('name',w,b[2],'wanted',want)
            elif a.get(k)!=b.get(k): add('entry field',w,k,a.get(k),b.get(k))
    if n.tempo!=(tempo[-1] if tempo else o.tempo): add('tempo',n.tempo,'wanted',tempo)
    x=bytearray(o.set)
    if tempo: x[o.tempoat]=tempo[-1]
    if bytes(x)!=n.set: add('settings bytes')
    if n.version!=o.version or n.headtag!=o.headtag: add('version')
    # what every section should hold: copies first, as each plan has at most one
    exp={};src={}
    oe={(e.pos,a.cv):(e,a) for e in o.elements for a in e.arr};ne={(e.pos,a.cv):(e,a) for e in n.elements for a in e.arr}
    if list(oe)!=list(ne): add('sections',set(oe)^set(ne));return D
    touched=defaultdict(set);keys=defaultdict(set);bars={};meter={};gone=set();chord={};snd={};copied={}
    for k,(e,a) in oe.items(): exp[k]=[[list(a.sound[t][0]),list(a.sound[t][1])] for t in range(8)]
    for p in ops:
        q=P(p['p']) if 'p' in p else None;t=p.get('t')
        if p['op']=='note':
            f=lambda a:(a[0],a[2],a[3],a[1],'x' if a[4] else 'n')
            if p['old']:
                exp[q][t][0].remove(f(p['old']));keys[q,t].add(p['old'][2])
            if p['new']: exp[q][t][0].append(f(p['new']));keys[q,t].add(p['new'][2])
            touched[q].add(t)
        elif p['op']=='ctl':
            c=exp[q][t][1]
            if p['old']:
                i=c.index(tuple(p['old']))
                if p['new']: c[i]=tuple(p['new'])
                else: del c[i]
            else: c.append(tuple(p['new']))
            c.sort(key=lambda z:z[0]);touched[q].add(t);keys[q,t].add('ctl')
        elif p['op']=='clear':
            exp[q][t][0]=[]
            if p['controls']: exp[q][t][1]=[]
            touched[q].add(t);keys[q,t].add('all')
        elif p['op']=='copy':
            a,b=P(p['from']),P(p['to']);copied[b]=a;touched[b]=set(range(8))
            exp[b]=[[list(oe[a][1].sound[t][0]),list(oe[a][1].sound[t][1])] for t in range(8)]
            bars[b]=oe[a][1].bars
            if oe[a][0].sig!=oe[b][0].sig: meter[b[0]]=oe[a][0].sig
            for t in range(8):
                if 3 in kinds(oe[a][1],t) and exp[b][t][0]:
                    if 3 not in kinds(oe[b][1],t):
                        k=[z for z in exp[b][t][0] if 48<=z[1]<96 and z[4]=='n'];exp[b][t][0]=k
                        if not k: exp[b][t][1]=[]
                        if 'uitar' not in text: add('unsaid','guitar commands left out')
                        stats['copies with strumming left out']+=1
        elif p['op']=='bars': bars[q]=p['n']
        elif p['op']=='meter': meter[P(p['ps'][0])[0]]=(p['beats'],p['unit'])
        elif p['op'] in('sound','expression'): snd[P(p['ps'][0])[0],t,p['op']]=p['v']
        elif p['op']=='source': chord[q,t]=bytes([p['type'],p['root']])
        elif p['op']=='delete': gone.add(q)
    # heads and setups
    h=bytearray(o.head);at=4+h[0];now=int.from_bytes(n.head[at:at+2],'big')
    for e in range(16): 
        m=[any(x[0] for c,(q,a) in z.items() if c[0]==e for x in a.sound.values()) for z in(oe,ne)]
        if m[1] and not now>>e&1: add('section with notes is not in the list of sections',MARK[e],'%04x -> %04x'%(o.mask,n.mask))
        # before version 5 the list names the sections that are stored, so it must stay
        if m[0] and not m[1] and o.version==5 and now>>e&1: add('section without notes stays in the list of sections',MARK[e])
        if m[1] and not m[0] and now>>e&1: stats['sections rightly added to the list']+=1
        if m[1]!=m[0]: h[at+(0 if e>7 else 1)]=h[at+(0 if e>7 else 1)]&~(1<<(e&7))|(n.head[at+(0 if e>7 else 1)]&1<<(e&7))
    if bytes(h)!=n.head: add('head',o.head.hex(),n.head.hex())
    reported=0
    m=re.findall(r'(\d+) notes? overlaps? another',text)
    if m: reported=int(m[0])
    remade=0
    for e,f in zip(o.elements,n.elements):
        z=bytearray(e.setup)
        if e.pos in meter: b,u=meter[e.pos];z[2 if o.version<4 else 1]=b<<3|u.bit_length()-1
        if bytes(z)!=f.setup or e.setuptag!=f.setuptag: add('setup',MARK[e.pos],e.setup.hex(),f.setup.hex())
        z=bytearray(e.sounds)
        for t in range(8):
            if (e.pos,t,'sound') in snd: z[6*t+1:6*t+4]=bytes(snd[e.pos,t,'sound'])
            if (e.pos,t,'expression') in snd: z[6*t]=snd[e.pos,t,'expression']
        for b,a in copied.items():
            if b[0]!=e.pos: continue
            had=bool(oe[b][1].pairs)
            for t in range(8):
                sx=oe[a][0].sounds[6*t:6*t+4]
                strum=3 in kinds(oe[a][1],t) and 3 not in kinds(oe[b][1],t) and oe[a][1].sound[t][0] and not exp[b][t][0]
                if (had or exp[b][t][0]) and not strum: z[6*t:6*t+4]=sx
        if bytes(z)!=f.sounds or e.soundtag!=f.soundtag:
            bad=[(i//6 if i<48 else 'list',i%6) for i in range(len(z)) if z[i]!=f.sounds[i]]
            add('sounds',MARK[e.pos],'(track,byte)',bad,bytes(z[:48]).hex(' ',6),f.sounds[:48].hex(' ',6))
    for k,(e,a) in oe.items():
        f,b=ne[k];w=mark(*k)
        if k in gone:
            if b.pairs or b.plays or b.len!=a.len: add('delete',w)
            continue
        sig=f.sig;res=k in bars or k[0] in meter
        L=a.len
        if res:
            q=4*384*sig[0]//sig[1]
            if a.pairs or k in copied: L=int(bars.get(k,a.bars)*q)
            else: L=None
            if L is not None and L!=b.len: add('bar count',w,b.len,'wanted',L);continue
            if L is None and not b.pairs: continue
            if L is None: L=b.len
        same=not res and not touched.get(k) and not any(c[0]==k for c in chord)
        if same:
            stats['untouched sections']+=1
            if a.raw!=b.raw: add('untouched section',w)
        if [x for x in a.other if x[0]<L]!=b.other and k not in copied: add('tempo message',w,a.other,b.other)
        for t in range(8):
            wt='%s %s'%(w,S.TRACKS[t])
            if not res and t not in touched.get(k,()) and (k,t) not in chord:
                stats['untouched tracks']+=1
                if phr(o,a,t)!=phr(n,b,t) or sorted(c for c in a.pairs if c[1]==t)!=sorted(c for c in b.pairs if c[1]==t): add('untouched track',wt)
                continue
            if (k,t) in chord and t not in touched.get(k,()):
                if kinds(oe[k][1],t)=={0}:
                    if phr(o,a,t)!=phr(n,b,t): add('untouched track',wt)
                    if 'key and chord' not in text.lower(): add('unsaid','new key and chord on a drum pattern is not saved',wt)
                    continue
                x=[p[:3]+(p[3][:-2],) for p in phr(o,a,t)];y=[p[:3]+(p[3][:-2],) for p in phr(n,b,t)]
                if x!=y or tails(n,b,t)!={chord[k,t]}: add('key and chord',wt,tails(n,b,t),chord[k,t])
                continue
            if t not in touched.get(k,()) and not a.sound[t][0] and not a.sound[t][1] and not b.sound[t][0] and not b.sound[t][1]: continue
            stats['edited tracks']+=1
            want=cut(exp[k][t][0],L);got=b.sound[t][0]
            stats['notes in edited tracks']+=len(want)
            x,y=Counter(want),Counter(got)
            if x!=y:
                # the app holds no notes without length: one that was edited or copied gets one tick
                pt=lambda z:Counter({}) if z is None else Counter(c[:3]+(max(1,c[3]),)+c[4:] for c in z.elements())
                if pt(x)==pt(y): stats['notes of 0 ticks now 1 tick']+=sum((x-y).values());stats['tracks with those']+=1;x=y
                else: x,y=pt(x),pt(y)
            if x!=y:
                lost,new=list((x-y).elements()),list((y-x).elements())
                on=lambda z:Counter((c[0],c[1],c[2],c[4]) for c in z);off=lambda z:Counter((c[0]+c[3],c[1],c[4]) for c in z)
                if on(lost)==on(new) and off(lost)==off(new):
                    remade+=len(lost)
                    stats['notes that swapped ends']+=len(lost)
                    # was the key touched at all?
                    if job['kind'] not in('copynew','copyover'):
                        for c in lost:
                            if c[1] not in keys[k,t]: add('swapped end on a key nobody touched',wt,c)
                elif on(lost)==on(new):
                    z=sorted(zip(sorted(lost),sorted(new)))[:3]
                    add('length',wt,'%d of %d;'%(len(lost),len(want)),'(tick,key,vel,len) wanted/got',z)
                else: add('notes',wt,'lost',sorted(lost)[:4],'gained',sorted(new)[:4],len(lost),len(new))
            end=letgo(exp[k][t][1],L);stats['bends and pedals let go at a new end']+=len(end);c1=[c for c in exp[k][t][1] if c[0]<L]+end;c2=b.sound[t][1]
            if sorted(c1)!=sorted(c2):
                add('controllers',wt,'lost',list((Counter(c1)-Counter(c2)).elements())[:4],'gained',list((Counter(c2)-Counter(c1)).elements())[:4])
            elif res and L<a.len and left(c2) and not left(a.sound[t][1]): add('bend or pedal left on where the section was cut',wt,[c for c in c2 if c[1]==6 or c[1:3]==(3,64)][-2:])
            elif c1!=c2 and 'ctl' not in keys[k,t]: add('controller order',wt,[p for p in zip(c1,c2) if p[0]!=p[1]][:3])
            # the order of every event whose key nobody touched
            if k not in copied and 'all' not in keys[k,t]:
                def rest(z): return [((min(q[0],L-1) if q[1] in(0,12) else q[0]),)+tuple(q[1:3] if q[1] in(0,12) else q[1:]) for q in z if q[0]<=L and not(q[1] in(0,1,12,13) and q[2] in keys[k,t]) and not(q[1] in(3,5,6) and ('ctl' in keys[k,t] or q[0]>=L))]
                u,v=rest(seq(o,a,t)+(end if 'ctl' not in keys[k,t] else [])),rest(seq(n,b,t))
                if res and L<a.len:   # notes that are cut end elsewhere: compare the beginnings only
                    u,v=[[q for q in z if q[1] in(1,13,3,5,6) and q[0]<L] for z in(u,v)]
                stats['events compared in order']+=len(u)
                if not(res and L<a.len):
                    r=lambda z:Counter((min(q[0],L-1),)+tuple(q[1:]) for q in z if q[1] in(0,12) and q[2] not in keys[k,t])
                    r1,r2=r(seq(o,a,t)),r(seq(n,b,t));stats['release strengths compared']+=sum(r1.values())
                    if r1!=r2 and Counter(z[:3] for z in r1.elements())==Counter(z[:3] for z in r2.elements()):
                        stats['release strengths changed']+=sum((r1-r2).values());add('release strength',wt,'lost',list((r1-r2).elements())[:3],'gained',list((r2-r1).elements())[:3])
                if u!=v:
                    if Counter(u)==Counter(v):
                        i=next(i for i in range(len(u)) if u[i]!=v[i]);add('order',wt,'before',u[max(0,i-1):i+3],'after',v[max(0,i-1):i+3])
                    else: add('events',wt,'lost',list((Counter(u)-Counter(v)).elements())[:4],'gained',list((Counter(v)-Counter(u)).elements())[:4])
            if got and not res:
                if kinds(a,t) and kinds(b,t)!=kinds(a,t): add('kind of pattern',wt,kinds(a,t),kinds(b,t))
                if k in copied:
                    ks=kinds(oe[copied[k]][1],t)
                    if ks and ks!=kinds(b,t) and 'Track Type' not in text and 'uitar' not in text: add('unsaid','track type',wt,ks,kinds(b,t))
            if got and t>1:
                w1=tails(o,oe[copied[k]][1],t) if k in copied else tails(o,a,t)
                if w1 and w1!={b''} and 3 not in kinds(b,t) and not tails(n,b,t)<=w1: add('recorded key',wt,w1,tails(n,b,t))
    if remade!=reported: add('overlap count','found %d, the app says %d'%(remade,reported))
    return D

def main():
    banks,plan,out=sys.argv[1:4];log={}
    for f in glob.glob(out+'/log-*.jsonl'):
        for l in filter(str.strip,open(f)): x=json.loads(l);log[x['id']]=x
    stats=Counter();by=defaultdict(Counter);why=Counter();diff=defaultdict(list);cur=None;bk=None;ref=defaultdict(Counter)
    for l in open(plan):
        j=json.loads(l);g=log.get(j['id']);k=j['kind'];by[k]['planned']+=1
        if j['file']!=cur: cur=j['file'];bk=S.read(banks+'/'+cur);raw=open(banks+'/'+cur,'rb').read()
        o=bk.styles[j['index']]
        if g is None: diff['no log'].append((j,''));continue
        if g['missing']: diff['app and reader disagree about the original'].append((j,g['missing'][:3]))
        if 'error' in g: diff['error'].append((j,g['error']));continue
        if g['problems']:
            by[k]['refused']+=1
            for p in g['problems']: ref[k][re.sub(r'[“"].*?[”"]','X',p)[-110:]]+=1
            continue
        by[k]['written']+=1
        B=S.read(out+'/'+j['id']+'.STY')
        if k=='none':
            mine={(f[0][0],)+tuple(f[0][1:3]):(f,t,b) for f,t,_,b in bk.res}
            for f,t,_,b in B.res:
                if (f,t,b)!=mine[(f[0][0],)+tuple(f[0][1:3])]: diff['untouched bytes'].append((j,f[2]))
            if g['changed']: diff['untouched says changed'].append((j,g['changed']))
        try: D=check(j,g,o,B,stats)
        except Exception as e:
            import traceback;D=[('CHECKER','%r %s'%(e,traceback.format_exc()[-300:]))]
        if D: by[k]['with differences']+=1
        for a,b in D: diff[a].append((j,b))
    for k,v in by.items(): print('%-12s %s'%(k,dict(v)))
    print(dict(stats))
    print('--- refusals')
    for k,c in ref.items():
        for r,n in c.most_common(3): print('  ',k,n,r)
    print('--- differences')
    for k,v in sorted(diff.items(),key=lambda x:-len(x[1])):
        print(k,len(v),'in',len({j['id'] for j,_ in v}),'edits',dict(Counter(j['kind'] for j,_ in v)))
        for j,d in v[:int(os.environ.get('SHOW','3'))]: print('     ',j['id'],str(d)[:600])
if __name__=='__main__': main()
