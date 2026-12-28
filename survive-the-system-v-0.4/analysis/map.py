import csv, sys, collections
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.collections import EllipseCollection
A="C:/Users/iib21/Documents/GitRepo/SurviveTheSystem/survive-the-system-v-0.4/analysis/"
lh=sys.argv[1]
R=[{k:(v if k=="kind" else float(v)) for k,v in r.items()} for r in csv.DictReader(open(A+f"density_{lh}m.csv"))]
T=[r for r in R if r["kind"]=="tree"]; H=[r for r in R if r["kind"]=="herb"]
ad=[r for r in H if r["stage"]==r["stages"]-1]; ta=[r for r in T if r["stage"]==r["stages"]-1]
c=collections.Counter((int(r["x"]//10),int(r["z"]//10)) for r in H)
v=sorted(c.get((i,j),0)/100 for i in range(20) for j in range(20))
print(f"[{lh} m] trees {len(T)} ({len(ta)} adult), herbs {len(H)} ({len(ad)} adult): {len(H)/40000:.3f} per m2")
print(f"  herbs per m2 in 10 m squares: min {v[0]:.2f}, median {v[200]:.2f}, max {v[-1]:.2f}, empty squares {sum(x==0 for x in v)}/400")
import random; random.seed(1); g=collections.defaultdict(list)
for r in H: g[(int(r["x"]//2),int(r["z"]//2))].append(r)
hit=0; n=40000
for _ in range(n):
    x,z=random.random()*200,random.random()*200
    hit+=any((r["x"]-x)**2+(r["z"]-z)**2<=r["r"]**2 for i in(-1,0,1) for j in(-1,0,1) for r in g[(int(x//2)+i,int(z//2)+j)])
L=sorted(r["light"] for r in H)
print(f"  ground under herb crowns {100*hit/n:.1f} %, herb crown radius {sorted(r['r'] for r in ad)[len(ad)//2]:.2f} m, light on herbs median {L[len(L)//2]:.2f}")
if len(sys.argv)>2:
    f,ax=plt.subplots(1,2,figsize=(16,8.6),dpi=110)
    def draw(a,x0,x1,lab):
        for S,col,al,ec in((T,"#2e7d32",.16 if x1-x0>100 else .22,"none"),(H,"#e91eb0",1,"none")):
            q=[r for r in S if x0-6<r["x"]<x1+6 and x0-6<r["z"]<x1+6]; d=[2*r["r"] for r in q]
            a.add_collection(EllipseCollection(d,d,[0]*len(q),units="x",offsets=[(r["x"],r["z"]) for r in q],transOffset=a.transData,facecolors=col,alpha=al,edgecolors=ec))
        a.set_xlim(x0,x1);a.set_ylim(x0,x1);a.set_aspect("equal");a.set_facecolor("#f4efe6");a.set_title(lab);a.set_xlabel("m")
    draw(ax[0],0,200,f"Whole world: {len(H):,} shade herbs ({len(H)/40000:.2f} per m²)")
    ax[0].add_patch(plt.Rectangle((80,80),40,40,fill=False,ec="black",lw=1.5))
    draw(ax[1],80,120,"The middle 40 × 40 m (black square)")
    f.suptitle("Shade herb (pink) under the trees (green, see-through; darker = more crowns), from above, 2,000 s, 2 m light layers")
    f.tight_layout(); f.savefig(A+"density_map.png")
