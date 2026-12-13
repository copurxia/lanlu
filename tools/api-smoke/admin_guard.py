
import json, subprocess, os, time, urllib.request, urllib.error
BASE="http://127.0.0.1:8091"
TOK={}
for l in open("/tmp/lanlu-apitest/tokens.env"):
    k,_,v=l.strip().partition("="); TOK[k]=v
ADMIN=TOK["ADMIN_TOKEN"]
def psql(sql):
    env=dict(os.environ); env["PGPASSWORD"]="lanlu"
    r=subprocess.run(["psql","-h","127.0.0.1","-U","lanlu","-d","lanlu_apitest","-tAc",sql],capture_output=True,text=True,env=env)
    return r.stdout.strip()
def call(m,p,b=None):
    d=json.dumps(b).encode() if b is not None else None
    h={"Authorization":"Bearer "+ADMIN}
    if d: h["Content-Type"]="application/json"
    r=urllib.request.Request(BASE+p,data=d,headers=h,method=m)
    try:
        with urllib.request.urlopen(r,timeout=30) as x:
            raw=x.read(); return x.status,(json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raw=e.read()
        try: return e.code,json.loads(raw)
        except Exception: return e.code,raw[:200].decode("utf-8","replace")
R=[]
def check(n,ok,detail=""):
    R.append((n,ok,detail)); print(("PASS " if ok else "FAIL ")+n+(" :: "+detail if detail else ""))
def admin_count():
    return int(psql("select count(*) from users where is_admin=true"))

print("== S1 零管理员保护")
# 复位：只留 admin(1) 一个管理员，保证 token 持有者是管理员
psql("update users set is_admin=(id=1)")
check("复位后恰好 1 个管理员", admin_count()==1, "admins=%d"%admin_count())

# 关键 1：降权最后一个管理员（自己） -> 409
st,d=call("PUT","/api/auth/admin/users/1/role",{"isAdmin":False})
check("降权最后一个管理员 -> 409", st==409, "status=%d body=%s"%(st,str(d)[:150]))
check("降权被拒后管理员仍为 1", admin_count()==1, "admins=%d"%admin_count())

# 关键 2：删除最后一个管理员（自己） -> 400
st,d=call("DELETE","/api/auth/admin/users/1")
check("删除最后一个管理员(自己) -> 400", st==400, "status=%d body=%s"%(st,str(d)[:150]))
check("删除被拒后管理员仍为 1", admin_count()==1, "admins=%d"%admin_count())

# 有后备管理员时：降权应成功
st,d=call("POST","/api/auth/admin/users",{"username":"guard_b_%d"%int(time.time()*1000),"isAdmin":True})
bid=d["data"]["user"]["id"]
check("创建后备管理员", admin_count()==2, "admins=%d"%admin_count())
st,d=call("PUT","/api/auth/admin/users/%d/role"%bid,{"isAdmin":False})
check("有后备管理员时降权成功", st==200, "status=%d body=%s"%(st,str(d)[:120]))
check("降权后备后管理员仍为 1", admin_count()==1, "admins=%d"%admin_count())

# 有后备管理员时：删除管理员应成功
st,d=call("POST","/api/auth/admin/users",{"username":"guard_c_%d"%int(time.time()*1000),"isAdmin":True})
cid=d["data"]["user"]["id"]
st,d=call("DELETE","/api/auth/admin/users/%d"%cid)
check("有后备管理员时删除管理员成功", st==200, "status=%d body=%s"%(st,str(d)[:120]))
check("删除后备后管理员仍为 1", admin_count()==1, "admins=%d"%admin_count())

# 清理遗留的临时管理员
psql("delete from users where username like 'guard_%'")
print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,detail in bad: print("FAILED:",n,"|",detail)
