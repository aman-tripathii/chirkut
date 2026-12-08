"""Gemini helper. The key is read from its file into the request header only; never printed."""
import base64,json,os,sys,urllib.request,urllib.error
BASE="https://generativelanguage.googleapis.com/v1beta/"
def call(path,body=None,timeout=600):
    key=open(os.path.expanduser("~/.gemini_test_key")).read().strip()
    r=urllib.request.Request(BASE+path,data=json.dumps(body).encode() if body else None,headers={"Content-Type":"application/json","x-goog-api-key":key})
    try: return json.load(urllib.request.urlopen(r,timeout=timeout))
    except urllib.error.HTTPError as e:
        print("HTTP",e.code,e.read().decode(errors='ignore').replace(key,"[key]")[:700]); sys.exit(1)
b64=lambda p:base64.b64encode(open(p,'rb').read()).decode()
def image(model,prompt,refs,out,aspect="9:16"):
    parts=[{"inline_data":{"mime_type":"image/png","data":b64(p)}} for p in refs]+[{"text":prompt}]
    d=call(f"models/{model}:generateContent",{"contents":[{"parts":parts}],"generationConfig":{"responseModalities":["IMAGE"],"imageConfig":{"aspectRatio":aspect}}})
    for p in d["candidates"][0].get("content",{}).get("parts",[]):
        i=p.get("inlineData") or p.get("inline_data")
        if i and not p.get("thought"):
            open(out,'wb').write(base64.b64decode(i["data"])); print("saved",out,d.get("usageMetadata",{}).get("candidatesTokenCount"),"tokens"); return
    print("no image:",json.dumps(d)[:500])
def video(prompt,first,last,out,seconds):
    d=call("interactions",{"model":"gemini-omni-1.2-flash","input":[{"type":"image","data":b64(first),"mime_type":"image/png"},{"type":"image","data":b64(last),"mime_type":"image/png"},{"type":"text","text":prompt}],"response_format":{"type":"video","duration":f"{seconds}s","aspect_ratio":"9:16","resolution":"720p"}},900)
    def find(o):
        if isinstance(o,dict):
            if str(o.get("mime_type","")).startswith("video") or o.get("type")=="video":
                if o.get("data") or o.get("uri"): return o
            for v in o.values():
                r=find(v)
                if r: return r
        if isinstance(o,list):
            for v in o:
                r=find(v)
                if r: return r
    v=find(d)
    if v and v.get("data"): open(out,'wb').write(base64.b64decode(v["data"])); print("saved",os.path.basename(out),d.get("usage",{}).get("total_output_tokens"),"tokens")
    else: print(os.path.basename(out),"no video; status",d.get("status"),json.dumps({k:(v if len(str(v))<300 else str(v)[:300]) for k,v in d.items()})[:900])
