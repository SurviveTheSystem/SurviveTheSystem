import re,matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
A="analysis/equation/"; runs=[]
for f in ("late_simulated.txt","faster_simulated.txt"):
    for l in open(A+f):
        if l.startswith("F seed") or l.startswith("F herb"):
            runs.append([(re.search(r"herb (\w)",l) or [0,"now"])[1],int(re.search(r"seed (\d+)",l)[1]),"Shade-sun" in l.split("D 0.003")[0],[],[]])
        else:
            n=list(map(int,re.findall(r"\d+",l))); runs[-1][3].append(n[0]); runs[-1][4].append(n[6:11])
R={(r[0],r[1]):r for r in runs if not r[2]}
N=["Big tree","Shade-sun bush","Shade herb","Fast sun herb","Sun bush"]; C=["#1f6b2e","#2aa7b3","#c935bd","#d9a400","#e0662a"]
f,ax=plt.subplots(3,3,figsize=(13,9),sharex=True,sharey=True)
T={"now":"Shade herb now","A":"Herb A (adult best light 0.2)","B":"Herb B (A + smaller, faster)"}
for i,h in enumerate(T):
    for j,s in enumerate((21,22,23)):
        a=ax[i,j]; _,_,_,t,y=R[h,s]
        for k in range(5): a.plot(t,[r[k] or float("nan") for r in y],color=C[k],lw=3 if k==2 else 1.6,label=N[k])
        a.axvline(1000,color="#999",ls=":",lw=1); a.set_yscale("log"); a.set_ylim(.8,3000); a.set_xlim(0,3000); a.grid(alpha=.25); a.set_title("%s, seed %d"%(T[h],s),fontsize=10)
for a in ax[2]: a.set_xlabel("time (s)")
for a in ax[:,0]: a.set_ylabel("plants alive (log)")
f.legend(*ax[0,0].get_legend_handles_labels(),loc="lower center",ncol=5,frameon=False)
f.suptitle("Five species at 0.3 % killed per second (dotted: 300 shade herbs sown)"); f.tight_layout(rect=(0,.04,1,1)); f.savefig(A+"faster_herb.png",dpi=130)
