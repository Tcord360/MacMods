import plistlib, json, os, subprocess, time, datetime, glob, base64
S=os.path.expanduser('~/Library/Application Support/com.apple.wallpaper/Store/Index.plist')
def show(x):
    if isinstance(x,dict): return {k:show(v) for k,v in x.items()}
    if isinstance(x,list): return [show(v) for v in x]
    if isinstance(x,bytes):
        try: return {'BPLIST':show(plistlib.loads(x))}
        except Exception: return x.hex()[:200]
    return str(x)
def dump(t):
    print('=====',t,os.path.exists(S))
    if os.path.exists(S): print(json.dumps(show(plistlib.load(open(S,'rb'))),indent=1)[:9000])
def shot(t):
    f=f'/tmp/{t}.jpg'; subprocess.run(['screencapture','-x','-t','jpg',f]); subprocess.run(['sips','-Z','480',f],capture_output=True)
    if os.path.exists(f): print('PIC',t,base64.b64encode(open(f,'rb').read()).decode())
subprocess.run(['sw_vers']); dump('before'); shot('before')
base=os.path.expanduser('~/Library/Application Support/com.apple.wallpaper')
os.system(f"find '{base}' /Library/Application\\ Support/com.apple.idleassetsd -maxdepth 4 | grep -v snapshots | head -20")
c=glob.glob('/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/*.json')+glob.glob(base+'/aerials/manifest/entries.json')+['/Library/Application Support/com.apple.idleassetsd/Customer/entries.json']
aid='4C108785-A7BA-422E-9C79-B0129F1D5550'
for f in c:
    if os.path.exists(f) and 'entries' in f:
        a=json.load(open(f))['assets']; x=a[0]; aid=x['id']; url=x.get('url-4K-SDR-240FPS'); print(f,len(a),aid,url)
v=f'/tmp/{aid}.mov'
subprocess.run(['curl','-sSk','--max-time','240','-o',v,url]); print('size',os.path.getsize(v) if os.path.exists(v) else None)
if int(os.uname().release.split('.')[0])<25:
    d='/Library/Application Support/com.apple.idleassetsd/Customer/4KSDR240FPS'
    subprocess.run(['sudo','mkdir','-p',d]); subprocess.run(['sudo','cp',v,d+'/'+aid+'.mov']); subprocess.run(['sudo','killall','idleassetsd'])
else:
    d=base+'/aerials/videos'; os.makedirs(d,exist_ok=True); subprocess.run(['cp',v,d+'/'+aid+'.mov']); subprocess.run(['xattr','-w','SourceURL',url,d+'/'+aid+'.mov'])
now=datetime.datetime.utcnow()
for kind in ['linked']:
    con=plistlib.dumps({'assetID':aid},fmt=plistlib.FMT_BINARY)
    def rec():
        return {'Type':'linked','Linked':{'Content':{'Choices':[{'Provider':'com.apple.wallpaper.choice.aerials','Files':[],'Configuration':con}],'Shuffle':'$null','EncodedOptionValues':'$null'},'LastSet':now,'LastUse':now}}
    p=plistlib.load(open(S,'rb')) if os.path.exists(S) else {}
    p.update({'AllSpacesAndDisplays':rec(),'SystemDefault':rec(),'Displays':{},'Spaces':{}})
    os.makedirs(os.path.dirname(S),exist_ok=True)
    plistlib.dump(p,open(S+'.new','wb'),fmt=plistlib.FMT_BINARY); os.replace(S+'.new',S)
    subprocess.run(['killall','WallpaperAgent','WallpaperAerialsExtension'])
    time.sleep(25); dump('after '+kind); shot('after')
    os.system("ps ax | grep -i wallpaper | grep -v grep")
    os.system("log show --last 1m --style compact --predicate 'subsystem CONTAINS \"wallpaper\" OR process CONTAINS \"Wallpaper\"' | grep -iE 'Translat|runtime|Updated store|ERROR' | cut -c1-330 | head -30")
    os.system("osascript -e 'tell application \"System Events\" to get picture of every desktop' 2>&1 | head -3")
