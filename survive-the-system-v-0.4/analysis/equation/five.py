import re,matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
A="analysis/equation/"; runs=[]
for l in open(A+"five_simulated.txt"):
    if l.startswith("F D"): runs.append([float(l.split()[2]),[],[]])
    else:
        n=list(map(int,re.findall(r"\d+",l))); runs[-1][1].append(n[0]); runs[-1][2].append(n[6:11])
N=["Big tree","Shade-sun bush","Shade herb","Fast sun herb","Sun bush"]; C=["#1f6b2e","#2aa7b3","#c935bd","#d9a400","#e0662a"]
f,ax=plt.subplots(2,3,figsize=(13,7),sharex=True,sharey=True)
for a,(d,t,y) in zip(ax.flat,runs):
    for k in range(5): a.plot(t,[r[k] if r[k] else float("nan") for r in y],color=C[k],lw=2,label=N[k])
    a.axvline(500,color="#999",ls=":",lw=1); a.set_yscale("log"); a.set_ylim(.8,5000); a.grid(alpha=.25)
    a.set_title("no perturbation" if d==0 else "%g %% killed per second"%(d*100))
for a in ax[1]: a.set_xlabel("time (s)")
for a in ax[:,0]: a.set_ylabel("plants alive (log scale)")
f.legend(*ax[0,0].get_legend_handles_labels(),loc="lower center",ncol=5,frameon=False)
f.suptitle("Five species together, 40 m world: a line that stops has died out (dotted: perturbations start)")
f.tight_layout(rect=(0,.05,1,1)); f.savefig(A+"five_species.png",dpi=130)
