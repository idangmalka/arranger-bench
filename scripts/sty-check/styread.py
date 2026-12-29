#!/usr/bin/env python3 -I
"""Independent reader for Korg .STY banks. Written from docs/KORG-STY-FORMAT.md and the bytes only.

python3 -I styread.py FILE...            one line per style and every broken rule
python3 -I styread.py --json FILE        everything, as JSON
"""
import sys, os, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from oc31 import oc31

class Bad(Exception): pass
def u(d,o,n):
    if o<0 or o+n>len(d): raise Bad('read past the end at %d'%o)
    return int.from_bytes(d[o:o+n],'big')

def chunks(d,a=0,e=None):
    e=len(d) if e is None else e; r=[]
    while a<e:
        t,l=u(d,a,4),u(d,a+4,4)
        if a+8+l>e: raise Bad('chunk %08x at %d runs over its parent'%(t,a))
        r.append((t,a,d[a+8:a+8+l])); a+=8+l
    return r

CRC=[]
for i in range(256):
    c=i<<24
    for _ in range(8): c=((c<<1)^0xEDB88320 if c>>31 else c<<1)&0xffffffff
    CRC.append(c)
def crc(d):
    c=0
    for b in d: c=(c<<8&0xffffffff)^CRC[c>>24^b]
    return c

KINDS={0x02000008:'drum',0x03000008:'bass',0x04000008:'acc',0x05010008:'gtr',0x05000108:'gtr'}
KNUM={'drum':0,'bass':1,'acc':2,'gtr':3}
TRACKS=['Drum','Perc','Bass','Acc1','Acc2','Acc3','Acc4','Acc5']
PARTS=['V1','V2','V3','V4','I1','I2','F1','F2','E1','E2','Break','I3','E3','F3','F4']

def stream(b):
    """-> length, [(tick, code, spare byte or None, data bytes)], tail"""
    total,n=u(b,0,4),u(b,4,4); p=8; e=8+n
    if e>len(b): raise Bad('event bytes run over the block')
    t=0; ev=[]; end=False
    while p<e:
        if end: raise Bad('events after the end')
        dt=0;k=0
        while p<e and b[p]&0x80: dt=dt<<7|b[p]&0x7f;p+=1;k+=1
        if p>=e: raise Bad('delta without event')
        t+=dt; c=b[p];p+=1; x=None
        if c&0x40: x=b[p];p+=1;c&=0xbf
        if c==9:
            ty=b[p];l=u(b,p+1,2);dat=b[p+3:p+3+l]
            if len(dat)<l or p+3+l>e: raise Bad('message too long')
            p+=3+l; ev.append((t,c,x,bytes([ty])+dat))
            if ty==0x2f: end=True
            elif ty!=0x7e: raise Bad('message type %02x'%ty)
        else:
            l={0:2,1:2,3:2,5:1,6:2,12:2,13:2}.get(c)
            if l is None: raise Bad('event code %02x at tick %d'%(c,t))
            dat=b[p:p+l];p+=l
            if p>e: raise Bad('event too long')
            if not dat[-1]&0x80 or any(v&0x80 for v in dat[:-1]): raise Bad('top bits wrong in event %02x %s'%(c,dat.hex()))
            ev.append((t,c,x,dat[:-1]+bytes([dat[-1]&0x7f])))
    if not end: raise Bad('no end message')
    if t!=total: raise Bad('deltas add up to %d, length says %d'%(t,total))
    return total,ev,b[e:]

def pair(ev,where,bad):
    """(tick,key,vel,len,'n'|'x') oldest start ended first; and everything that is not a note"""
    op={};notes=[];ctl=[]
    for t,c,x,d in ev:
        if c in(1,13):
            n=[t,d[0],d[1],None,'n' if c==1 else 'x'];notes.append(n);op.setdefault((c==1,d[0]),[]).append(n)
        elif c in(0,12):
            q=op.get((c==0,d[0]))
            if not q: bad.append('%s: end without start, key %d tick %d'%(where,d[0],t));continue
            n=q.pop(0);n[3]=t-n[0]
        elif c!=9: ctl.append((t,c)+tuple(d))
    for q in op.values():
        for n in q: bad.append('%s: note never ends, key %d tick %d'%(where,n[1],n[0]))
    return [tuple(n) for n in notes],ctl

class Phrase:
    def __init__(s,tag,raw,i,bad):
        if tag not in KINDS: raise Bad('phrase tag %08x'%tag)
        s.tag,s.raw,s.kind=tag,raw,KINDS[tag]
        s.len,s.ev,s.tail=stream(raw)
        if len(s.tail)!=(0 if s.kind=='drum' else 2): bad.append('phrase %d: tail %s for %s'%(i,s.tail.hex(),s.kind))
        s.notes,s.ctl=pair(s.ev,'phrase %d'%i,bad)

class Style: pass

def style(body):
    s=Style(); s.raw=body; s.bad=[]
    top=chunks(body)
    if len(top)!=1 or top[0][0]&0xff00ffff!=0x01000000: raise Bad('style root')
    s.version=top[0][0]>>16&255
    if s.version not in(0,2,4,5): s.bad.append('version %d'%s.version)
    ch=chunks(top[0][2])
    if ch[0][0]>>24!=1 or ch[1][0]!=0x02000000: raise Bad('style head')
    s.headtag,s.head=ch[0][0],ch[0][2]
    n=s.head[0]; s.innername=s.head[1:1+n]; s.mask=u(s.head,4+n,2)
    pool=chunks(ch[1][2])
    if pool[0][0]!=0x01000008: raise Bad('pool head')
    ph=pool[0][2]; P,S=u(ph,0,2),u(ph,2,2)
    if len(ph)!=4+2*S or len(pool)!=P+1: raise Bad('pool counts')
    s.slots=[u(ph,4+2*i,2) for i in range(S)]
    first=list(dict.fromkeys(s.slots))
    if first!=list(range(1,P+1)): s.bad.append('phrases are not numbered by first use')
    s.phrases=[Phrase(t,b,i+1,s.bad) for i,(t,_,b) in enumerate(pool[1:])]
    s.elements=[];at=0
    el=ch[2:]
    pos=list(range(15)) if s.version==5 else [i for i in range(16) if s.mask>>i&1]
    if len(pos)!=len(el): raise Bad('%d elements, mask %04x'%(len(el),s.mask))
    for ps,(t,_,b) in zip(pos,el):
        if t!=0x03000000: raise Bad('element tag')
        c=chunks(b);e=Style();s.elements.append(e);e.pos=ps
        if c[0][0]>>24!=1 or c[1][0]>>24!=2: raise Bad('element order')
        e.setuptag,e.setup=c[0][0],c[0][2]; e.soundtag,e.sounds=c[1][0],c[1][2]
        o=2 if s.version<4 else 1
        e.cvs=[i for i in range(8) if e.setup[0]>>i&1]
        e.sig=(e.setup[o]>>3,1<<(e.setup[o]&7)); nt=e.setup[o+1]
        if nt!=(22 if s.version<4 else 24): s.bad.append('chord table of %d'%nt)
        e.table=list(e.setup[o+2:o+2+nt]); e.after=e.setup[o+2+nt:]
        extra={0x02000008:0,0x02000208:4,0x02000308:5,0x02000408:6}.get(e.soundtag)
        if extra is None or len(e.sounds)!=48+8*extra: raise Bad('sound block %08x of %d'%(e.soundtag,len(e.sounds)))
        e.tracks=[tuple(e.sounds[6*i:6*i+6]) for i in range(8)]
        e.lists=[tuple(e.sounds[48+8*j:56+8*j]) for j in range(extra)]
        ar=c[2:]
        if len(ar)!=len(e.cvs): raise Bad('arrangements against chord variation mask')
        e.arr=[]
        for cv,(t,_,b) in zip(e.cvs,ar):
            if t!=0x03000008: raise Bad('arrangement tag')
            w='%s CV%d'%(PARTS[ps],cv+1)
            a=Style();e.arr.append(a);a.cv,a.raw=cv,b
            a.len,ev,tail=stream(b); n=tail[0]
            if len(tail)!=1+2*n: raise Bad('arrangement tail')
            a.pairs=[(tail[1+2*i],tail[2+2*i]) for i in range(n)]
            a.slots=s.slots[at:at+n];at+=n
            if len(a.slots)!=n: raise Bad('slots run out')
            if [p[1] for p in a.pairs]!=sorted(p[1] for p in a.pairs): s.bad.append(w+': pairs not in track order')
            for (k,tr),nr in zip(a.pairs,a.slots):
                if tr>7 or KNUM[s.phrases[nr-1].kind]!=k: s.bad.append(w+': kind of pair and phrase differ')
            run={};a.plays=[];a.other=[];busy={}
            for t,c,x,d in ev:
                if c!=9: s.bad.append(w+': event %d in arrangement'%c);continue
                if d[0]==0x2f: continue
                m=d[1:]
                if m[0]==3 and len(m)==4:
                    if m[1] in run or m[1]>=n: raise Bad(w+': start of slot %d'%m[1])
                    run[m[1]]=t
                elif m[0]==4: a.plays.append((run.pop(m[1]),t,m[1]))
                elif m[0]==2: a.other.append((t,m[1]))
                else: raise Bad(w+': message '+m.hex())
            for i,t in run.items(): a.plays.append((t,a.len,i))   # not said by the document: runs to the end
            a.plays.sort()
            q=4*384*e.sig[0]//e.sig[1]
            a.bars=a.len/q
            if a.len%q: s.bad.append(w+': %d ticks in %d/%d'%((a.len,)+e.sig))
            a.sound={i:([],[]) for i in range(8)}; a.used=set()
            for f,t,i in a.plays:
                p=s.phrases[a.slots[i]-1];tr=a.pairs[i][1]
                if busy.get(tr,0)>f: s.bad.append(w+': two phrases at once on '+TRACKS[tr])
                busy[tr]=t; a.used.add(i)
                if p.len==0 or (t-f)%p.len or t==f: s.bad.append(w+': play %d..%d of a phrase of %d'%(f,t,p.len))
                if not p.len: continue
                x=f
                while x<t:
                    a.sound[tr][0].extend((x+n[0],)+n[1:] for n in p.notes)
                    a.sound[tr][1].extend((x+n[0],)+n[1:] for n in p.ctl); x+=p.len
    if at!=len(s.slots): s.bad.append('%d slots left over'%(len(s.slots)-at))
    return s

def settings(tag,x):
    """-> [(tempo, its offset, rule)]. Only these places: at the top, or inside 00000000 / 01000000."""
    def one(l): 
        for t,o,b in l:
            if t in(0x8,0x10008): return [(b[17],o+17,'%08x'%t)]
        return []
    top=[(t,a+8,b) for t,a,b in chunks(x)]
    got=one(top)
    for t,o,b in top:
        if t: continue
        for t2,a2,b2 in chunks(b):
            if t2!=0x01000000: continue
            for t3,a3,b3 in chunks(b2):
                at=o+a2+8+a3+8
                if t3==0x04000108: got.append((b3[7],at+7,'%08x'%t3))
                elif t3==0x04020008:
                    p=8
                    for _ in range(2): p=b3.index(0,p)+1
                    p+=4+u(b3,p,4)+1       # 4-byte count, that many letters (no zero after them), one flag byte
                    got.append((b3[p],at+p,'%08x'%t3))
    return got

class Bank: pass
def bank(d):
    B=Bank();B.bad=[];B.styles=[]
    if u(d,0,4)!=0x01000114 or u(d,4,4)!=len(d)-8: raise Bad('container')
    R=chunks(d,8)
    if R[0][0]!=0x02000018 or R[0][2][7:11]!=b'KORF' or len(R[0][2])!=12: raise Bad('KORF')
    if R[1][0]!=0x05010018 or R[-1][0]!=0xFE000018: raise Bad('table or index')
    T=R[1][2];p=0;B.entries=[]
    while p<len(T):
        l=u(T,p,2);e=T[p:p+2+l];p+=2+l
        if crc(e[:-4])!=u(e,len(e)-4,4): B.bad.append('entry %d: checksum'%len(B.entries))
        f={};q=4
        for _ in range(u(e,2,2)): i,k=u(e,q,2),u(e,q+2,2);f[i]=e[q+4:q+4+k];q+=4+k
        if q!=len(e)-4: B.bad.append('entry %d: length'%len(B.entries))
        B.entries.append(f)
    res=R[2:-1];ix=R[-1][2]
    want=b'KBEG'+b''.join((r[1]).to_bytes(4,'big') for r in R[1:-1])+b'KEND'+(len(R)-2).to_bytes(4,'big')
    B.index=ix
    if ix!=want: B.bad.append('index')
    if len(res)!=len(B.entries): raise Bad('entries and resources differ')
    B.res=[]
    for f,(t,o,b) in zip(B.entries,res):
        if t&0x20:
            if b[:4]!=b'OC31': raise Bad('packing '+repr(b[:4]))
            n=int.from_bytes(b[4:8],'little')
            x,q=oc31(b,8,2<<20);c=0
            for y in x:c^=y
            if len(x)!=n or q!=len(b)-1 or c!=b[-1]: B.bad.append('packed block at %d: size %d/%d, end %d/%d, xor %d/%d'%(o,len(x),n,q,len(b)-1,c,b[-1]))
        else: x=b
        B.res.append((f,t,x,b))
    sty={};se={}
    for f,t,x,b in B.res:
        k=tuple(f[0][1:3]); (sty if f[0][0]==2 else se if f[0][0]==7 else {})[k]=(f,t,x)
        if (f[0][0],t&~0x20) not in((2,0x06000010),) and not(f[0][0]==7 and t>>24==9): B.bad.append('type %d with tag %08x'%(f[0][0],t))
    if set(sty)!=set(se): B.bad.append('styles and settings do not match')
    for k,(f,t,x) in sty.items():
        try: s=style(x)
        except (Bad,IndexError,ValueError) as e: s=Style();s.bad=['unreadable: %s'%e];s.elements=None;s.raw=x
        s.key,s.fields=k,f;s.name=f[2].split(b'\0')[0]
        if k in se:
            s.settag,s.set=se[k][1:]
            s.setfields=se[k][0]
            try:g=settings(s.settag,s.set)
            except (Bad,ValueError,IndexError) as e:g=[];s.bad.append('settings: %s'%e)
            if len(g)!=1:s.bad.append('tempo found %d times'%len(g))
            s.tempo,s.tempoat,s.temporule=g[0] if g else (None,None,None)
        B.styles.append(s)
    return B

def read(path): return bank(open(path,'rb').read())

if __name__=='__main__':
    js='--json' in sys.argv; out=[]
    N=dict(styles=0,notes=0,phrases=0,arrangements=0,readable=0,noteons=0)
    for f in [a for a in sys.argv[1:] if a!='--json']:
        B=read(f)
        for x in B.bad: print(os.path.basename(f),x)
        for s in B.styles:
            N['styles']+=1
            if s.elements is None: print(os.path.basename(f),s.name,s.tempo,s.bad);continue
            N['readable']+=1;N['phrases']+=len(s.phrases);N['noteons']+=sum(len(p.notes) for p in s.phrases)
            for x in s.bad: print(os.path.basename(f),s.name,x)
            for e in s.elements:
                for a in e.arr:N['arrangements']+=1;N['notes']+=sum(len(v[0]) for v in a.sound.values())
            if js: out.append(dict(name=s.name.decode('latin1'),version=s.version,tempo=s.tempo,elements=[dict(part=PARTS[e.pos],sig=e.sig,chords=e.table,sounds=e.tracks,lists=e.lists,
                 cvs=[dict(cv=a.cv+1,ticks=a.len,tempo=a.other,tracks={TRACKS[i]:dict(notes=v[0],controllers=v[1]) for i,v in a.sound.items() if v[0] or v[1]}) for a in e.arr]) for e in s.elements]))
    print(json.dumps(out) if js else N)
