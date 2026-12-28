from pathlib import Path
import zipfile,io,plistlib,struct,hashlib
ipa=Path('original.ipa').read_bytes()
assert hashlib.sha256(ipa).hexdigest()=='8e056dadd297a9138ee4110ec8b9d9ffd430a7600ecd4c9ec49f60a16e437614'
base='Payload/TensorFoldQwen4.app/'
plist=base+'Info.plist'
dest=Path("TensorFold-Logo-Update-0.7.0-ESign.ipa")
assets={'TF20@2x.png':40,'TF20@3x.png':60,'TF29@2x.png':58,'TF29@3x.png':87,'TF40@2x.png':80,'TF40@3x.png':120,'TF60@2x.png':120,'TF60@3x.png':180,'TF76.png':76,'TF76@2x.png':152,'TF83.5@2x.png':167}
with zipfile.ZipFile(io.BytesIO(ipa)) as z:
    info=plistlib.loads(z.read(plist))
    info['CFBundleDisplayName']='TensorFold'
    assert info['CFBundleIdentifier']=='org.bobclawblaw.tensorfold-qwen4'
    info['CFBundleVersion']='7.2'
    files=['TF20','TF29','TF40','TF60']
    info['CFBundleIcons']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':files}}
    info['CFBundleIcons~ipad']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':files+['TF76','TF83.5']}}
    info['CFBundleIconFiles']=files
    exe=base+info['CFBundleExecutable']
    payload=z.read(exe)
    with zipfile.ZipFile(dest,'w',compression=zipfile.ZIP_DEFLATED) as out:
        for i in z.infolist():
            data=plistlib.dumps(info,fmt=plistlib.FMT_BINARY) if i.filename==plist else z.read(i)
            out.writestr(i,data)
        for fname,size in assets.items():
            png=Path('icon-sizes',str(size)+'.png').read_bytes()
            assert struct.unpack_from('>II',png,16)==(size,size) and png[25]==2
            meta=zipfile.ZipInfo(base+fname)
            meta.create_system=3
            meta.external_attr=0o100644<<16
            out.writestr(meta,png)
with zipfile.ZipFile(dest) as z:
    assert z.testzip() is None and z.read(exe)==payload and z.getinfo(exe).external_attr>>16 & 0o111
    assert plistlib.loads(z.read(plist))==info
    for name in assets: assert base+name in z.namelist()
    print(info['CFBundleIdentifier'],info['CFBundleVersion'],len(assets),len(payload),hashlib.sha256(dest.read_bytes()).hexdigest())

