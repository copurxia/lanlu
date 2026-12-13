#!/usr/bin/env python3
"""SSE list heartbeat/ping interval and connection behaviour."""
import socket, time, json
T=[l.split("=",1)[1].strip() for l in open("/tmp/lanlu-apitest/tokens.env") if l.startswith("ADMIN_TOKEN=")][0]
def read_sse(path, seconds, label):
    s=socket.create_connection(("127.0.0.1",8091),timeout=3)
    s.sendall(("GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer %s\r\nAccept: text/event-stream\r\n\r\n"%(path,T)).encode())
    t0=time.time(); buf=b""; events=[]
    s.settimeout(1.0)
    try:
        while time.time()-t0<seconds:
            try:
                chunk=s.recv(65536)
            except socket.timeout:
                continue
            if not chunk: break
            buf+=chunk
            while b"\n\n" in buf:
                block,buf=buf.split(b"\n\n",1)
                ev=None; data=[]
                for line in block.decode("utf-8","replace").splitlines():
                    if line.startswith("event:"): ev=line.split(":",1)[1].strip()
                    elif line.startswith("data:"): data.append(line.split(":",1)[1])
                events.append((round(time.time()-t0,2),ev,len(" ".join(data))))
    finally:
        s.close()
    print(label, "events:", events[:20])
    gaps=[round(events[i][0]-events[i-1][0],2) for i in range(1,len(events))]
    print("  gaps:", gaps[:20])
    return events

e1=read_sse("/api/admin/taskpool/tasks",35,"LIST (idle)")
pings=[x for x in e1 if x[1]=="ping"]
print("list ping count in 35s:",len(pings),"first ping at",pings[0][0] if pings else None)
e2=read_sse("/api/admin/taskpool/999999999/stream",5,"DETAIL missing task")
