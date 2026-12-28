import re,matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
A="analysis/equation/"; R={}
for l in open(A+"long_simulated.txt"):
    if l.startswith("seed"): R[int(l.split()[1])]=c=[[],[],[]]
    elif " adults " in l:
        n=list(map(int,re.findall(r"\d+",l))); c[0].append(n[0]); c[1].append(n[6:11]); c[2].append(n[1:6])
N=["Big tree","Shade-sun bush","Shade herb A","Fast sun herb","Sun bush"]; C=["#1f6b2e","#2aa7b3","#c935bd","#d9a400","#e0662a"]
f,ax=plt.subplots(3,1,figsize=(11,9),sharex=True,sharey=True)
late=[[],[]]
for a,(s,(t,y,ad)) in zip(ax,R.items()):
    for k in range(5): a.plot(t,[r[k] or float("nan") for r in y],color=C[k],lw=2.6 if k==2 else 1.6,label=N[k])
    a.set_yscale("log"); a.set_ylim(20,2000); a.grid(alpha=.25); a.set_title("seed %d"%s,fontsize=10); a.set_ylabel("plants alive (log)"); a.axvline(1000,color="#999",ls=":")
    i=[j for j,x in enumerate(t) if x>=3000]
    print(s,"after 3000 s: min",[min(y[j][k] for j in i) for k in range(5)],"mean",[round(sum(y[j][k] for j in i)/len(i)) for k in range(5)])
    late[0]+=[y[j] for j in i]; late[1]+=[ad[j] for j in i]
for q,v in zip(("all","adults"),late): print(q,"per 100 m2, mean:",[round(sum(r[k] for r in v)/len(v)/16,1) for k in range(5)])
ax[2].set_xlabel("time (s)"); f.legend(*ax[0].get_legend_handles_labels(),loc="lower center",ncol=5,frameon=False)
f.suptitle("Five species, 0.3 % killed per second, 40 m world (dotted: shade herb sown)"); f.tight_layout(rect=(0,.04,1,1)); f.savefig(A+"long_run.png",dpi=120)
