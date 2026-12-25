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
    if os.path.exists(S): print(json.dumps(show(plistlib.load(open(S,'rb'))),indent=1)[:6000])
def shot(t):
    f=f'/tmp/{t}.jpg'; subprocess.run(['screencapture','-x','-t','jpg',f]); subprocess.run(['sips','-Z','480',f],capture_output=True)
    if os.path.exists(f): print('PIC',t,base64.b64encode(open(f,'rb').read()).decode())
subprocess.run(['sw_vers']); dump('before'); shot('before')
base=os.path.expanduser('~/Library/Application Support/com.apple.wallpaper')
os.system(f"find '{base}' /Library/Application\\ Support/com.apple.idleassetsd -maxdepth 4 | head -40")
c=glob.glob('/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/*.json')+glob.glob(base+'/aerials/manifest/entries.json')+['/Library/Application Support/com.apple.idleassetsd/Customer/entries.json']
aid='4C108785-A7BA-422E-9C79-B0129F1D5550'
for f in c:
    if os.path.exists(f) and 'entries' in f:
        a=json.load(open(f))['assets']; aid=a[0]['id']; print(f,len(a),aid)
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
    os.system("log show --last 1m --style compact --predicate 'subsystem CONTAINS \"wallpaper\" OR process CONTAINS \"Wallpaper\"' | grep -iE 'aerial|asset|store|decod|error|fail|choice' | cut -c1-330 | head -90")
    os.system("osascript -e 'tell application \"System Events\" to get picture of every desktop' 2>&1 | head -3")
