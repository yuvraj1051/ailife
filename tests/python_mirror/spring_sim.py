"""Numerical sanity check of the SimpleSpringBones verlet math (mirrors simple_spring_bones.gd):
a 3-bone hair chain hanging from a head that is shaken, must stay bounded, keep bone length,
respect the 45deg limit, and settle to rest when the head stops."""
import math, random
def add(a,b): return [a[i]+b[i] for i in range(3)]
def sub(a,b): return [a[i]-b[i] for i in range(3)]
def mul(a,s): return [x*s for x in a]
def ln(a): return math.sqrt(sum(x*x for x in a))
def nz(a):
    l=ln(a); return [x/l for x in a] if l>1e-9 else [0,0,0]
def dot(a,b): return sum(a[i]*b[i] for i in range(3))
def cross(a,b): return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
def rot(v,axis,ang):
    c,s=math.cos(ang),math.sin(ang)
    return add(add(mul(v,c),mul(cross(axis,v),s)),mul(axis,dot(axis,v)*(1-c)))
def lerp(a,b,t): return [a[i]+(b[i]-a[i])*t for i in range(3)]

stiffness,drag,gravity,max_angle=0.12,0.35,2.5,math.radians(45)
L=0.1
def step(chain_heads_fn, state, dt):
    frames=dt*60; pull=1-(1-stiffness)**frames; keep=(1-drag)**frames
    tails=[]
    for i,b in enumerate(state):
        head = chain_heads_fn(i, tails)
        rest_dir=[0,-1,0]
        rest_tail=add(head,mul(rest_dir,L))
        if not b['init']:
            b['cur']=b['prev']=rest_tail; b['init']=True
        vel=mul(sub(b['cur'],b['prev']),keep)
        nxt=add(add(b['cur'],vel),[0,-gravity*dt*dt,0])
        nxt=lerp(nxt,rest_tail,pull)
        d=nz(sub(nxt,head))
        ang=math.acos(max(-1,min(1,dot(rest_dir,d))))
        if ang>max_angle:
            ax=nz(cross(rest_dir,d)); d=rot(rest_dir,ax,max_angle)
        nxt=add(head,mul(d,L))
        b['prev']=b['cur']; b['cur']=nxt
        tails.append(nxt)
        b['ang']=min(ang,max_angle)
    return tails

state=[{'init':False,'cur':None,'prev':None} for _ in range(3)]
random.seed(1)
maxdev=0; maxlen_err=0
t=0.0
for frame in range(1200):
    dt=1/60
    t+=dt
    shake = frame<600
    root=[0.05*math.sin(t*12) if shake else 0.0, 1.6, 0.03*math.sin(t*7) if shake else 0.0]
    def heads(i,tails): return root if i==0 else tails[i-1]
    tails=step(heads,state,dt)
    for i,b in enumerate(state):
        h=heads(i,tails)
        maxlen_err=max(maxlen_err,abs(ln(sub(b['cur'],h))-L))
        maxdev=max(maxdev,b['ang'])
final=[ln(sub(state[i]['cur'],[0,1.6-(i+1)*L,0])) for i in range(3)]
print("max bone angle during shake (deg): %.1f (limit 45)"%math.degrees(maxdev))
print("max bone-length error: %.2e"%maxlen_err)
print("final tail offset from rest (m): "+", ".join("%.4f"%x for x in final))
ok = math.degrees(maxdev)<=45.001 and maxlen_err<1e-9 and max(final)<0.01
print("PASS" if ok else "FAIL"); raise SystemExit(0 if ok else 1)
