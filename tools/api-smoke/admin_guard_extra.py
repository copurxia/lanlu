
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
def admin_count(): return int(psql("select count(*) from users where is_admin=true"))

print("== S1 补充：非本人删除最后一个管理员")
# 造两个管理员：admin(1, 持 token) + tmp。先把 tmp 降权，只留 admin 一个管理员。
st,d=call("POST","/api/auth/admin/users",{"username":"guard_d_%d"%int(time.time()*1000),"isAdmin":True})
tmp=d["data"]["user"]["id"]
check("创建临时管理员", admin_count()==2, "admins=%d"%admin_count())
call("PUT","/api/auth/admin/users/%d/role"%tmp,{"isAdmin":False})
check("降权临时管理员后只剩 admin", admin_count()==1, "admins=%d"%admin_count())
# 用 admin(1) 的 token 删除最后一个管理员 admin(1)：这是“删自己”，会先撞 self 保护。
# 反过来验证：把 admin(1) 降权、tmp 升为管理员，用 tmp 的 token 删 admin(1)（最后一个？此时 tmp 是唯一管理员，admin 不是管理员）。
# 真正要测的是“操作者 A 删除同为管理员的 B，且 B 是最后一个”——这在 A 也是管理员时不可能（至少 2 个管理员）。
# 因此非本人路径的“最后一个管理员”只可能在 A 自己也是管理员且 B 是唯一其他管理员时出现，
# 此时删除 B 后系统仍有 A，是安全的，应允许。
st,d=call("POST","/api/auth/admin/users",{"username":"guard_e_%d"%int(time.time()*1000),"isAdmin":True})
e=d["data"]["user"]["id"]
check("再建一个管理员（共 2）", admin_count()==2, "admins=%d"%admin_count())
st,d=call("DELETE","/api/auth/admin/users/%d"%e)
check("删除非自己的管理员（还有另一个管理员）-> 200", st==200, "status=%d body=%s"%(st,str(d)[:150]))
check("删除后管理员仍为 1", admin_count()==1, "admins=%d"%admin_count())
psql("delete from users where username like 'guard_%'")
print("\n==== SUMMARY ====")
bad=[x for x in R if not x[1]]
print("checks=%d pass=%d fail=%d"%(len(R),len(R)-len(bad),len(bad)))
for n,ok,detail in bad: print("FAILED:",n,"|",detail)
