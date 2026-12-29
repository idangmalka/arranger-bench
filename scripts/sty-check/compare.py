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

NTTS=lambda t:(0,1,2,3) if t==2 else (0,1,2,3,32,35)
def heard(a): return any(n for n,_ in a.sound.values())
def stylekind(s,t):
    k={k for e in s.elements for a in e.arr for k,x in a.pairs if x==t}
    return 3 if 3 in k else min(k) if k else 0 if t<2 else 1 if t==2 else 2
def strums(a,t): return {(n[1],max(1,n[2]),n[4]) for n in a.sound[t][0]}
def clipped(ns,L): return [n[:3]+(min(n[3],L-n[0]),n[4]) for n in ns if n[0]<L]

def carried(same,sa,s2,do,da,t,u):
    '''what one track brings to another, and what has to be said if it brings nothing: notes, controllers, words'''
    ns,cs=sa.sound[t]
    if not ns: return [],[],None
    if 3 in kinds(sa,t):
        if same and t==u and 3 in kinds(da,u) and strums(sa,t)<=strums(da,u) and len(tails(do,da,u))==1 and tails(do,da,u)==tails(s2,sa,t): return ns,cs,None
        return [],[],'Strumming stays behind'
    if 3 in kinds(da,u) or stylekind(do,u)==3: return [],[],'Guitar Mode track in the open style'
    drums=t<2 or 0 in kinds(sa,t);k=stylekind(do,u)
    if drums and k and u<2: return (ns,cs,None) if same and t==u else ([],[],'stored like a melody')
    if drums!=(k==0): return [],[],"can't trade places"
    return ns,cs,None

def barred(job,a,b,ns,L):
    '''the notes after a job on the ticks a to b of a section of L'''
    w=b-a;r=[]
    for n in ns:
        t,e=n[0],n[0]+n[3];put=lambda t,e:r.append((t,n[1],n[2],e-t,n[4]))
        if job[0]=='I': put(*((t+w,e+w) if t>=a else (t,e)))
        elif job[0]=='C':
            if t>=b: put(t-w,e-w)
            elif t<a: put(t,e if e<=a else a if e<b else e-w)
        elif t>=b: put(t+w,e+w)
        elif t<a: put(t,e+w if e>=(b-1 if b==L else b) else e)
        else:
            again=[m[0]+w for m in ns if a<=m[0]<b and m[1]==n[1] and m[4]==n[4] and m[0]+w<e]
            put(t,min(again) if e>b and again else e);put(t+w,e+w)
    return r

REST={(3,1):(0,),(3,2):(0,),(3,64):(0,),(6,):(0,64),(5,):(0,)}
def states(cs):
    '''after each tick with an event: what each controller, the bend and the pressure stand at'''
    now={};r={}
    for c in cs: now[(3,c[2]) if c[1]==3 else (c[1],)]=tuple(c[3:] if c[1]==3 else c[2:]);r[c[0]]=dict(now)
    return r
def at(st,ticks,t):
    import bisect
    i=bisect.bisect_right(ticks,t);return st[ticks[i-1]] if i else {}
def ridden(job,a,b,cs,got,L,setting):
    '''whether every controller stands where it stood when the same music played before. Gives the first place where one does not'''
    w=b-a;s1,s2=states(cs),states(got);k1,k2=sorted(s1),sorted(s2);old=L-w if job[0]!='C' else L+w
    back=(lambda t:t if t<a else t-w) if job[0]=='I' else (lambda t:t if t<a else t+w) if job[0]=='C' else (lambda t:t if t<b else t-w)
    check={t for t in k2}|{t for t in k1 if t<L}|{t+w for t in k1}|{t-w for t in k1}|{0,a,b,a+w}
    for t in sorted(x for x in check if 0<=x<L):
        # expression that no controller has set yet stands where the section's own setting puts it
        g={**REST,(3,11):(setting,),**at(s2,k2,t)}
        if job[0]=='I' and a<=t<a+w:
            if g.get((3,64),(0,))[0]>=64 or g.get((6,),(0,64))!=(0,64): return t,'held in an empty bar',g
            continue
        x=at(s1,k1,back(t))
        for c in set(x)|set(g):
            if job[0]=='C' and b==old and t>=L-1 and c in((3,64),(6,)): continue
            if c in x and g.get(c)!=x[c]: return t,c,'is',g.get(c),'was',x[c]
            if c not in x and c in REST and g.get(c)!=REST[c]: return t,c,'is',g[c],'was never set'
    return None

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

def check(job,log,o,B,stats,bank):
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
    table={};trans={};jobs={};kept=set();touched=defaultdict(set);keys=defaultdict(set);bars={};meter={};gone=set();chord={};snd={};snd2={};copied={}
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
        elif p['op'] in('copy','xcopy'):
            what=p.get('what','Chord Variation');same='index' not in p;so=o if same else bank[p['index']];a,b=P(p['from']),P(p['to']);said=' '.join(log.get('said',[]))
            theirs={(e.pos,x.cv):(e,x) for e in so.elements for x in e.arr};L2=None
            pairs=[(a,b)]
            if what=='Section':
                src=[x for x in sorted(theirs) if x[0]==a[0] and heard(theirs[x][1])];room=[x for x in sorted(oe) if x[0]==b[0]];free=[x[1] for x in room];put={}
                for x in src:
                    if x[1] in free: put[x[1]]=x[1];free.remove(x[1])
                for x in src:
                    if x[1] not in put and free: put[x[1]]=free.pop(0)
                pairs=[((a[0],x),(b[0],y)) for x,y in put.items()]
                first=min(put.values());tt=theirs[src[0]][0].table;tt=[put.get(x,first) for x in tt]+[first]*24
                table[b[0]]=[x+1 for x in tt[:len(oe[room[0]][0].table)]]
                for x in room:
                    if x[1] not in put.values() and heard(oe[x][1]) or x[1] not in put.values() and oe[x][1].pairs:
                        if o.version==5 or not heard(oe[x][1]): gone.add(x)
                        else: kept.add(x)
                if len(src)>len(room) and 'behind' not in said: add('unsaid','chord variations left behind')
            others=[x for x in oe if x[0]==b[0] and x not in [y for _,y in pairs] and x not in gone and heard(oe[x][1])]
            for a,b in pairs:
                sig=theirs[a][0].sig;L=theirs[a][1].len
                if what!='Track':
                    m=oe[b][0].sig if others or what!='Section' and any(x[0]==b[0] and x!=b and oe[x][1].pairs for x in oe) else sig
                    if m!=oe[b][0].sig: meter[b[0]]=m
                    bars[b]=L/(4*384*m[0]//m[1])
                    if m!=sig and 'counted in' not in said: add('unsaid','other time signature')
                for t,u in ([(p['t'],p['u'])] if what=='Track' else [(t,t) for t in range(8)]):
                    ns,cs,why=carried(same,theirs[a][1],so,o,oe[b][1],t,u)
                    if why and why not in said: add('unsaid',why,mark(*b),S.TRACKS[u])
                    if why: stats['tracks left behind']+=1
                    if what=='Track':
                        D2=oe[b][1].len;ns,cs=[(x+n[0],)+n[1:] for x in range(0,D2,L) for n in ns],[(x+n[0],)+n[1:] for x in range(0,D2,L) for n in cs]
                        cs=[c for c in cs if c[0]<D2]+letgo(cs,D2);ns=clipped(ns,D2)
                    # the app takes no controllers from a track without notes
                    exp[b][u]=[list(ns),list(cs) if ns else []];touched[b].add(u);keys[b,u].add('copy')
                    if ns: copied[b,u]=(so,theirs[a],t)
                    shared=any(oe[x][1].sound[u][0] for x in others)
                    if ns and not shared and (b[0],u) not in snd2: snd2[b[0],u]=(theirs[a][0],t,2 if 3 in kinds(theirs[a][1],t) else stylekind(o,u),so)
                    if ns and shared and theirs[a][0].sounds[6*t:6*t+4]!=oe[b][0].sounds[6*u:6*u+4] and 'keeps its own sound' not in said: add('unsaid','shared sound',mark(*b),S.TRACKS[u])
                stats['copies checked']+=1
            if what=='Section':
                # one whose tracks all stayed behind can't play a chord
                alive=[y[1] for _,y in pairs if any(exp[y][u][0] for u in range(8))]
                table[b[0]]=[x if x-1 in alive else min(alive)+1 for x in table[b[0]]]
        elif p['op']=='barjob':
            for m in p['ps']:
                q=P(m);sig=oe[q][0].sig;bar=4*384*sig[0]//sig[1];a1,b1=p['from']*bar,(p['from']+p['n'])*bar;jobs[q]=(p['job'],a1,b1)
                for t in range(8): exp[q][t][0]=barred(p['job'],a1,b1,[n[:3]+(max(1,n[3]),n[4]) for n in exp[q][t][0]],oe[q][1].len);keys[q,t].add('job')
                touched[q]=set(range(8));bars[q]=int(oe[q][1].bars)+(-p['n'] if p['job'][0]=='C' else p['n'])
        elif p['op']=='table': table[P(p['section'])[0]]=p['v']
        elif p['op']=='transpose': trans[P(p['section'])[0],p['t']]=(p['ntt'],p['low'],p['high'])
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
        if e.pos in table:
            i=(2 if o.version<4 else 1)+2;z[i:i+len(e.table)]=bytes(x-1 for x in table[e.pos][:len(e.table)]);stats['chord tables checked']+=1
        if bytes(z)!=f.setup or e.setuptag!=f.setuptag: add('setup',MARK[e.pos],e.setup.hex(),f.setup.hex())
        z=bytearray(e.sounds)
        for t in range(8):
            if (e.pos,t,'sound') in snd: z[6*t+1:6*t+4]=bytes(snd[e.pos,t,'sound'])
            if (e.pos,t,'expression') in snd: z[6*t]=snd[e.pos,t,'expression']
            if (e.pos,t) in trans:
                ntt,low,high=trans[e.pos,t];z[6*t+4],z[6*t+5]=low,high
                if e.lists[3:]: z[48+24+t]=ntt
                stats['NTT and key ranges checked']+=1
            if (e.pos,t) in snd2:
                g,x,k,so=snd2[e.pos,t]
                # a number above 127 stands for none, and then the old one stays
                if all(y<128 for y in g.sounds[6*x+1:6*x+4]): z[6*t+1:6*t+4]=g.sounds[6*x+1:6*x+4]
                if g.sounds[6*x]<128: z[6*t]=g.sounds[6*x]
                if k in(1,2) and t>1:
                    if g.lists[3:] and e.lists[3:] and g.lists[3][x] in NTTS(t): z[48+24+t]=g.lists[3][x]
                    lo,hi=g.sounds[6*x+4:6*x+6]
                    if lo<=hi<128: z[6*t+4],z[6*t+5]=lo,hi
        if bytes(z)!=f.sounds or e.soundtag!=f.soundtag:
            bad=[(i//6 if i<48 else 'list',i%6) for i in range(len(z)) if z[i]!=f.sounds[i]]
            add('sounds',MARK[e.pos],'(track,byte)',bad,bytes(z[:48]).hex(' ',6),f.sounds[:48].hex(' ',6))
    for k,(e,a) in oe.items():
        f,b=ne[k];w=mark(*k)
        if k in gone:
            # in a new time signature an empty chord variation keeps its number of bars
            old,q=(4*384*x.sig[0]//x.sig[1] for x in (e,f))
            if b.pairs or b.plays or b.len!=(a.len if f.sig==e.sig else max(1,-(-a.len//old))*q): add('delete',w)
            continue
        sig=f.sig;res=k in bars or k[0] in meter
        L=a.len
        if res:
            q=4*384*sig[0]//sig[1]
            if a.pairs or any(c[0]==k for c in copied): L=int(bars.get(k,a.bars)*q)
            else: L=None
            if L is not None and L!=b.len: add('bar count',w,b.len,'wanted',L);continue
            if L is None and not b.pairs: continue
            if L is None: L=b.len
        same=not res and not touched.get(k) and not any(c[0]==k for c in chord)
        if same:
            stats['untouched sections']+=1
            if a.raw!=b.raw: add('untouched section',w)
        if [x for x in a.other if x[0]<L]!=b.other: add('tempo message',w,a.other,b.other)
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
                    if not keys[k,t]&{'copy','job'}:
                        for c in lost:
                            if c[1] not in keys[k,t]: add('swapped end on a key nobody touched',wt,c)
                elif on(lost)==on(new):
                    z=sorted(zip(sorted(lost),sorted(new)))[:3]
                    add('length',wt,'%d of %d;'%(len(lost),len(want)),'(tick,key,vel,len) wanted/got',z)
                else: add('notes',wt,'lost',sorted(lost)[:4],'gained',sorted(new)[:4],len(lost),len(new))
            if k in jobs:
                y=ridden(*jobs[k],exp[k][t][1],b.sound[t][1],L,f.sounds[6*t]);stats['controller states after a bar job']+=len(b.sound[t][1])
                if y: add('controllers after a bar job',wt,jobs[k],y)
            end=letgo(exp[k][t][1],L);stats['bends and pedals let go at a new end']+=len(end);c1=[c for c in exp[k][t][1] if c[0]<L]+end;c2=b.sound[t][1]
            if k in jobs: pass
            elif sorted(c1)!=sorted(c2):
                add('controllers',wt,'lost',list((Counter(c1)-Counter(c2)).elements())[:4],'gained',list((Counter(c2)-Counter(c1)).elements())[:4])
            elif res and L<a.len and left(c2) and not left(a.sound[t][1]): add('bend or pedal left on where the section was cut',wt,[c for c in c2 if c[1]==6 or c[1:3]==(3,64)][-2:])
            elif c1!=c2 and 'ctl' not in keys[k,t]: add('controller order',wt,[p for p in zip(c1,c2) if p[0]!=p[1]][:3])
            # the order of every event whose key nobody touched
            if not keys[k,t]&{'copy','job','all'}:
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
            if got and t>1:
                w1=tails(copied[k,t][0],copied[k,t][1][1],copied[k,t][2]) if (k,t) in copied else tails(o,a,t)
                if 3 in kinds(b,t):
                    stats['guitar tracks edited']+=1
                    if tails(n,b,t)!=tails(o,a,t) or {x[2] for x in phr(n,b,t)}!={x[2] for x in phr(o,a,t)}: add('guitar pattern',wt,tails(o,a,t),tails(n,b,t))
                    if not strums(b,t)<=strums(a,t): add('strumming the track never had',wt,sorted(strums(b,t)-strums(a,t))[:4])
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
            if g.get('early'): by[k]['refused before saving']+=1
            for p in g['problems']: ref[k][re.sub(r'[“"].*?[”"]','X',p)[-110:]]+=1
            continue
        by[k]['written']+=1
        B=S.read(out+'/'+j['id']+'.STY')
        if k=='none':
            mine={(f[0][0],)+tuple(f[0][1:3]):(f,t,b) for f,t,_,b in bk.res}
            for f,t,_,b in B.res:
                if (f,t,b)!=mine[(f[0][0],)+tuple(f[0][1:3])]: diff['untouched bytes'].append((j,f[2]))
            if g['changed']: diff['untouched says changed'].append((j,g['changed']))
        try: D=check(j,g,o,B,stats,bk.styles)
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
