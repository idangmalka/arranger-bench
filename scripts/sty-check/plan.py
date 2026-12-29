"""Makes the edits from this reader's own view of the banks: python3 -I plan.py BANKS OUT.jsonl SEED [rounds]"""
import sys,os,glob,json,random
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import styread as S
MARK=['v1','v2','v3','v4','i1','i2','f1','f2','e1','e2','br','i3','e3','f3','f4']
def mark(p,cv): return '%scv%d'%(MARK[p],cv+1)
MAXCV=lambda p:6 if p<4 else 2
KINDS=['velocity','length','move','key','add','delete','clear','guitarclear','copynew','copyover','bars','sound','expression','tempo','name','meter','newtrack','controller','source','deletecv','allvel','mix','guitaredit','barsnotes','barjob','barjobs','guitarmove','table','deletetabled','transpose','fromvariation','fromsection','fromtrack']

def view(s):
    v={}
    for e in s.elements:
        for a in e.arr:
            gt={t for (k,t) in a.pairs if k==3}
            if a.pairs: v[e.pos,a.cv]=(e,a,gt)      # the app shows a section that holds a pattern, also one without notes
    return v
def N(n): return [n[0],n[3],n[1],n[2],1 if n[4]=='x' else 0]     # tick, length, key, velocity, noise

def tracks(v,rng,gtr=False):
    r=[(p,t) for p,(e,a,g) in v.items() for t in range(8) if a.sound[t][0] and (t in g)==gtr]
    return rng.choice(r) if r else None

def make(kind,s,v,rng,bank=()):
    ops=[]
    def note(p,t,old,new): ops.append(dict(op='note',p=mark(*p),t=t,old=old,new=new))
    def one(kind):
        x=tracks(v,rng,kind in('guitarclear','guitaredit'))
        if x is None: return False
        p,t=x;e,a,g=v[p];L=a.len;ns=a.sound[t][0]
        some=rng.sample(ns,min(len(ns),rng.randint(1,5)))
        if kind=='velocity' or kind=='guitaredit':
            for n in some: m=N(n);m[3]=rng.randint(1,127);note(p,t,N(n),m)
        elif kind=='length':
            for n in some:
                m=N(n);m[1]=rng.choice([rng.randint(1,max(1,2*n[3])),rng.randint(1,max(1,L-n[0])),max(1,n[3]-1),n[3]+1]);note(p,t,N(n),m)
        elif kind=='move':
            for n in some: m=N(n);m[0]=min(L-1,max(0,rng.choice([n[0]+rng.randint(-200,200),rng.randrange(L),n[0]+rng.choice([-1,1])])));note(p,t,N(n),m)
        elif kind=='key':
            for n in some: m=N(n);m[2]=min(127,max(0,n[1]+rng.randint(-12,12)));note(p,t,N(n),m)
        elif kind=='add':
            for _ in range(rng.randint(1,6)):
                k=rng.choice([rng.randint(0,127),rng.choice(ns)[1]]);tk=rng.choice([rng.randrange(L),rng.choice(ns)[0]])
                note(p,t,None,[tk,rng.randint(1,max(1,min(1600,L-tk))),k,rng.randint(1,127),0])
        elif kind=='delete':
            for n in some: note(p,t,N(n),None)
        elif kind=='allvel':
            f=rng.uniform(.5,1.5)
            for n in ns: m=N(n);m[3]=min(127,max(1,int(m[3]*f)));note(p,t,N(n),m)
        elif kind in('clear','guitarclear'): ops.append(dict(op='clear',p=mark(*p),t=t,controls=rng.random()<.5))
        return True
    if kind in('velocity','length','move','key','add','delete','clear','guitarclear','allvel','guitaredit'):
        if not one(kind): return None
    elif kind=='mix':
        seen=set()
        for _ in range(4):
            q=len(ops);one(rng.choice(['velocity','length','move','add','delete']))
            if len(ops)>q:
                k=(ops[-1]['p'],ops[-1]['t'])
                if k in seen: del ops[q:]
                seen.add(k)
        ops.append(dict(op='tempo',bpm=rng.randint(30,250)));ops.append(dict(op='name',name='Mixed %d'%rng.randint(0,999)))
    elif kind in('copynew','copyover'):
        src=rng.choice([q for q in v if any(n for n,_ in v[q][1].sound.values())])
        el={e.pos:e for e in s.elements}
        if kind=='copynew':
            free=[p for p in el if not any(q[0]==p for q in v)]
            c=[(p,rng.randrange(MAXCV(p))) for p in free]+[(p,c) for p in el if p not in free for c in range(MAXCV(p)) if (p,c) not in v and c in el[p].cvs]
        else: c=[q for q in v if q!=src]
        c=[q for q in c if q[1] in el[q[0]].cvs]
        if not c: return None
        ops.append({'op':'copy','from':mark(*src),'to':mark(*rng.choice(c))})
    elif kind in('bars','barsnotes'):
        p=rng.choice([q for q in v if kind=='bars' or v[q][1].len>=2*v[q][1].len/v[q][1].bars] or list(v));a=v[p][1];b=int(a.bars) if a.bars==int(a.bars) else None
        if not b: return None
        n=rng.choice([x for x in(b-1,b+1,b*2,max(1,b//2)) if 1<=x<=32 and x!=b])
        ops.append(dict(op='bars',p=mark(*p),n=n))
        if kind=='barsnotes':
            t=[t for t in range(8) if a.sound[t][0] and t not in v[p][2]]
            if t:
                t=rng.choice(t);x=rng.choice(a.sound[t][0]);m=N(x);m[3]=m[3]%127+1;note(p,t,N(x),m)
    elif kind in('sound','expression'):
        p=rng.choice(list(v));t=rng.randrange(8);ps=[mark(*q) for q in v if q[0]==p[0]]
        if kind=='sound': ops.append(dict(op='sound',ps=ps,t=t,v=[rng.choice([120,121]),rng.randrange(128),rng.randrange(128)]))
        else: ops.append(dict(op='expression',ps=ps,t=t,v=rng.randrange(128)))
    elif kind=='tempo': ops.append(dict(op='tempo',bpm=rng.choice([30,250,rng.randint(31,249)])))
    elif kind=='name': ops.append(dict(op='name',name=''.join(rng.choice('ABCabc 0123(-)&!') for _ in range(rng.randint(1,20))).strip() or 'X'))
    elif kind=='meter':
        p=rng.choice(list(v))[0];old=v[[q for q in v if q[0]==p][0]][0].sig
        m=rng.choice([x for x in((4,4),(3,4),(2,4),(6,8),(5,4),(7,8),(9,8),(12,8)) if x!=old])
        ops.append(dict(op='meter',ps=[mark(*q) for q in v if q[0]==p],beats=m[0],unit=m[1]))
    elif kind=='newtrack':
        c=[(p,t) for p,(e,a,g) in v.items() for t in range(8) if not a.sound[t][0] and t not in g and (any(n for n,_ in a.sound.values()) or rng.random()<.2)]
        if not c: return None
        p,t=rng.choice(c);L=v[p][1].len
        for _ in range(rng.randint(1,8)):
            tk=rng.randrange(L);note(p,t,None,[tk,rng.randint(1,max(1,min(1600,L-tk))),rng.randint(24,96),rng.randint(1,127),0])
    elif kind=='controller':
        p,t=tracks(v,rng) or (None,None)
        if p is None: return None
        a=v[p][1];cs=a.sound[t][1]
        for _ in range(3):
            x=rng.choice(['add','del','set'])
            if x=='add' or not cs: new=[rng.randrange(a.len)]+rng.choice([[3,rng.choice([1,2,10,11,16,64,71,74,80,81]),rng.randrange(128)],[6,rng.randrange(128),rng.randrange(128)],[5,rng.randrange(128)]]);ops.append(dict(op='ctl',p=mark(*p),t=t,old=None,new=new))
            else:
                c=rng.choice(cs)
                if any(o['old']==list(c) for o in ops): continue
                n=list(c);n[-1]=(n[-1]+rng.randint(1,100))%128
                ops.append(dict(op='ctl',p=mark(*p),t=t,old=list(c),new=n if x=='set' else None))
    elif kind=='source':
        c=[(p,t) for p,(e,a,g) in v.items() for t in range(2,8) if a.sound[t][0] and t not in g]
        if not c: return None
        p,t=rng.choice(c);ops.append(dict(op='source',p=mark(*p),t=t,root=rng.randrange(12),type=rng.randrange(24)))
    elif kind in('barjob','barjobs'):
        # one chord variation, or all of a section, as the app's sheet offers it
        c=[q for q in v if v[q][1].bars==int(v[q][1].bars)]
        if not c: return None
        p=rng.choice(c);ps=[p] if kind=='barjob' else [q for q in c if q[0]==p[0]]
        lo,hi=min(int(v[q][1].bars) for q in ps),max(int(v[q][1].bars) for q in ps)
        job=rng.choice(['Insert Empty Bars','Cut Bars','Duplicate Bars'])
        if job=='Cut Bars':
            if lo<2: return None
            n=rng.randint(1,lo-1);a=rng.randint(0,lo-n)
        elif job=='Insert Empty Bars': a=rng.randint(0,lo);n=rng.randint(1,4)
        else: a=rng.randrange(lo);n=rng.randint(1,min(lo-a,4))
        if job!='Cut Bars' and hi+n>32: return None
        ops.append({'op':'barjob','job':job,'ps':[mark(*q) for q in ps],'from':a,'n':n})
    elif kind=='guitarmove':
        # strumming made only of commands that are there: moved, repeated, shortened or taken out
        x=tracks(v,rng,True)
        if x is None: return None
        p,t=x;a=v[p][1];ns=a.sound[t][0]
        for n in rng.sample(ns,min(len(ns),rng.randint(1,5))):
            m=N(n);w=rng.choice(['move','copy','length','delete'])
            if w=='length': m[1]=rng.randint(1,max(1,a.len-n[0]))
            else: m[0]=rng.randrange(a.len);m[1]=min(m[1],max(1,a.len-m[0]))
            note(p,t,None if w=='copy' else N(n),None if w=='delete' else m)
    elif kind in('table','deletetabled'):
        c=[q for q in v if v[q][0].table and any(n for n,_ in v[q][1].sound.values())]
        if not c: return None
        p=rng.choice(c)[0];cv=[q[1]+1 for q in c if q[0]==p]
        if kind=='deletetabled':
            if s.version!=5 or len(cv)<2: return None
            x=cv.pop(rng.randrange(len(cv)));ops.append(dict(op='delete',p=mark(p,x-1)))
        ops.append(dict(op='table',section=mark(p,0),v=[rng.choice(cv) for _ in range(24)]))
    elif kind=='transpose':
        c=[(p,t) for p,(e,a,g) in v.items() for t in range(2,8) if a.sound[t][0] and t not in g and all(k in(1,2) for k,x in a.pairs if x==t)]
        if not c: return None
        p,t=rng.choice(c);ops.append(dict(op='transpose',section=mark(p[0],0),t=t,ntt=rng.choice([0,1,2,3] if t==2 else [0,1,2,3,32,35]),low=rng.randint(0,83),high=rng.randint(83,127)))
    elif kind in('fromvariation','fromsection','fromtrack'):
        # from another style of the same bank
        o=[(i,view(x)) for i,x in enumerate(bank) if x is not s and x.elements]
        o=[(i,w,[q for q in w if any(n for n,_ in w[q][1].sound.values())]) for i,w in o];o=[x for x in o if x[2]]
        if not o: return None
        i,w,full=rng.choice(o);src=rng.choice(full);el={e.pos:e for e in s.elements};op={'op':'xcopy','index':i}
        if kind=='fromtrack':
            t=rng.choice([t for t in range(8) if w[src][1].sound[t][0]]);dst=rng.choice(list(v))
            op.update(what='Track',t=t,u=t if rng.random()<.7 else rng.choice([0,1] if t<2 else [2,3,4,5,6,7]))
        elif kind=='fromsection': op['what']='Section';dst=(rng.choice(list(el)),0);src=(src[0],0)
        else: op['what']='Chord Variation';p=rng.choice(list(el));dst=(p,rng.choice(el[p].cvs))
        op['from']=mark(*src);op['to']=mark(*dst);ops.append(op)
    elif kind=='deletecv':
        c=[q for q in v if s.version==5 and q[1] not in v[q][0].table and sum(r[0]==q[0] for r in v)>1]
        if not c: return None
        ops.append(dict(op='delete',p=mark(*rng.choice(c))))
    return ops
if __name__=='__main__':
    rng=random.Random(int(sys.argv[3]));out=open(sys.argv[2],'w');rounds=int(sys.argv[4]) if len(sys.argv)>4 else 1;n=0
    for f in sorted(glob.glob(sys.argv[1]+'/*.STY')):
        bank=S.read(f).styles
        for i,s in enumerate(bank):
            if not s.elements: continue
            v=view(s)
            for r in range(rounds):
                for k in (['none'] if r==0 else [])+KINDS:
                    ops=[] if k=='none' else make(k,s,v,rng,bank)
                    if ops is None or (not ops and k!='none'): continue
                    n+=1;out.write(json.dumps(dict(id='%s-%03d-%s-%d'%(os.path.basename(f)[:-4],i,k,r),file=os.path.basename(f),index=i,kind=k,ops=ops))+'\n')
    print(n)
