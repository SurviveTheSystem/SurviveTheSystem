import csv,random,collections,math,sys
A="C:/Users/iib21/Documents/GitRepo/SurviveTheSystem/survive-the-system-v-0.4/analysis/"
R=[{k:(v if k=="kind" else float(v)) for k,v in r.items()} for r in csv.DictReader(open(A+sys.argv[1]))]
T=[r for r in R if r["kind"]=="tree" and r["h"]>0.9]; H=[r for r in R if r["kind"]=="herb"]
c=collections.Counter((int(r["x"]//10),int(r["z"]//10)) for r in H)
g=collections.defaultdict(list)
for r in T: g[(int(r["x"]//2),int(r["z"]//2))].append(r)
random.seed(1); D={"empty":collections.Counter(),"some":collections.Counter(),"dense":collections.Counter()}
for _ in range(60000):
    x,z=random.random()*200,random.random()*200
    k=sum((r["x"]-x)**2+(r["z"]-z)**2<=r["r"]**2 for i in(-1,0,1) for j in(-1,0,1) for r in g[(int(x//2)+i,int(z//2)+j)])
    q=c.get((int(x//10),int(z//10)),0); D["empty" if q<=3 else "dense" if q>=45 else "some"][min(k,3)]+=1
for n,v in D.items():
    t=sum(v.values()) or 1; print(sys.argv[1],n,"ground share %.2f"%(t/60000)," crowns above 0/1/2/3+: "," ".join("%.2f"%(v[k]/t) for k in range(4)))
v=[c.get((i,j),0) for i in range(20) for j in range(20)]
print("  herbs",len(H),"adults",sum(r["stage"]==1 for r in H),"empty squares",sum(x==0 for x in v),"squares with <=3:",sum(x<=3 for x in v), "median per m2 %.2f"%(sorted(v)[200]/100))
# distance of herbs-to-nearest-herb-patch: share of seeds range
