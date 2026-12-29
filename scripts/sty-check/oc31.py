"""OC31 decoder, worked out from the bytes (the document gives only 'an LZ77 stream').

00 n / 01 hi lo / 02..0F       literals: n+18 / 16-bit length / code+2; 01 00 00 ends the stream
10..1F, 20..3F                 copy; low 3 or 5 bits + 2 is the length, 0 = one more byte (+10 or +34), 1 = 16-bit length
                               then 14 bits of distance and 2 bits: how many loose literals follow (big-endian)
40..FF                         copy of 3 to 8, 11 bits of distance, 2 bits of loose literals
"""
def oc31(s,p,limit=1<<22,stat=None):
    o=bytearray(); prev=''
    n=len(s)
    def seen(k,v):
        if stat is not None:
            a=stat.get(k); stat[k]=(1,v,v) if a is None else (a[0]+1,min(a[1],v),max(a[2],v))
    while True:
        b=s[p];p+=1
        if b<16:
            if b==1:
                t=s[p]<<8|s[p+1];p+=2;seen('run16',t)
                if t==0: return bytes(o),p
            elif b: t=b+2
            else: t=18+s[p];p+=1
            if prev=='run': raise ValueError('run after run at %d'%p)
            if p+t>n: raise ValueError('run past the end')
            o+=s[p:p+t];p+=t;prev='run';continue
        if b>=64:
            L=(b>>5)+1;d=((b&31)<<6)+(s[p]>>2)+1;st=s[p]&3;p+=1;k='short'
        else:
            k,m=('mid',31) if b>=32 else ('far',7)
            L=b&m
            if L==0: L=m+3+s[p];p+=1;seen(k+' len8',L)
            elif L==1: L=s[p]<<8|s[p+1];p+=2;seen(k+' len16',L)
            else: L+=2;seen(k+' len',L)
            w=s[p]<<8|s[p+1];p+=2;st=w&3
            d=(w>>2)+1 if b>=32 else ((b&8)<<11)+(w>>2)+0x4001
        seen(k+' dist',d)
        if d>len(o): raise ValueError('distance %d with %d out, code %02x at %d'%(d,len(o),b,p))
        q=bytes(o[len(o)-d:len(o)-d+L])
        o+=q if len(q)==L else (q*(L//d+1))[:L]
        o+=s[p:p+st];p+=st;prev='copy'
        if len(o)>limit: raise ValueError('too large')
