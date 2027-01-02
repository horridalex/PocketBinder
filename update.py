"""Build a Feather/AltStore feed from an unsigned Pocket Binder GitHub release."""
import json, os, plistlib, re, sys, zipfile
from hashlib import sha256
from pathlib import Path
from urllib.parse import quote

def icon_url(repo):
    # Use the actual iPhone app icon; changing its content invalidates cached URLs.
    icon_path = Path('App/Icons/App60@3x.png')
    digest = sha256((Path(__file__).resolve().parent / icon_path).read_bytes()).hexdigest()[:12]
    return f'https://raw.githubusercontent.com/{repo}/main/{quote(icon_path.as_posix())}?v={digest}'

def generate(repo, release, ipa, previous):
    assets = [a for a in release['assets'] if a['name'].lower().endswith('.ipa')]
    if len(assets) != 1 or release['draft'] or release['prerelease']:
        raise ValueError('Publish a stable release with exactly one IPA.')
    asset = assets[0]
    if ipa.stat().st_size != asset['size']:
        raise ValueError('IPA size mismatch')
    with zipfile.ZipFile(ipa) as z:
        paths=z.namelist()
        if any(n.lower().endswith(('.p12','.mobileprovision','.pfx','pocketbinder.json')) or '/_CodeSignature/' in n for n in paths):
            raise ValueError('Use an unsigned IPA without user or signing data')
        infos=[n for n in paths if re.fullmatch('Payload/[^/]+[.]app/Info.plist',n)]
        if len(infos)!=1 or z.getinfo(infos[0]).file_size>1000000:
            raise ValueError('Expected one application')
        info=plistlib.loads(z.read(infos[0]))
        binary=infos[0][:-10]+info['CFBundleExecutable']
        if z.getinfo(binary).file_size<1:
            raise ValueError('Missing app binary')
    bundle=info['CFBundleIdentifier']
    ver=info['CFBundleShortVersionString']
    build=str(info['CFBundleVersion'])
    if bundle!='app.pocketbinder.personal.k7n84' or not re.fullmatch(r'[0-9]+(?:[.][0-9]+){1,2}',ver):
        raise ValueError('Wrong bundle or version')
    if release['tag_name'] not in ('v'+ver,ver):
        raise ValueError('Tag must match the app version, e.g. v'+ver)
    root='https://github.com/'+repo
    icon=icon_url(repo)
    url=asset['browser_download_url']
    if not url.startswith(root+'/releases/download/'+quote(release['tag_name'],safe='')+'/'):
        raise ValueError('Unexpected download address')
    item=dict(version=ver,build=build,date=release['published_at'],size=asset['size'],downloadURL=url,
              localizedDescription=(release.get('body') or '포켓 바인더 '+ver)[:2000],minOSVersion=info.get('MinimumOSVersion','16.0'))
    history=previous['apps'][0]['versions'] if previous else []
    versions=[item]+[i for i in history if i['version']!=ver]
    versions.sort(key=lambda i: tuple(map(int,i['version'].split('.'))),reverse=True)
    top=versions[0]
    app=dict(name='포켓 바인더',bundleIdentifier=bundle,developerName=repo.split('/')[0],iconURL=icon,
             localizedDescription='TCG Pocket 미션 달성 체크 · 히든 미션 포함 C1까지 · 카드 이미지·보상 아이콘 · iCloud Drive 동기화',tintColor='5145DC',
             appPermissions={},versions=versions,version=top['version'],versionDate=top['date'],size=top['size'],downloadURL=top['downloadURL'])
    return dict(name='포켓 바인더',identifier=repo.replace('/','.').lower()+'.feather',website=root,iconURL=icon,apps=[app])

if __name__=='__main__':
    repo=os.environ['GITHUB_REPOSITORY']
    release=json.loads(Path(sys.argv[1]).read_text())
    target=Path('source.json')
    old=json.loads(target.read_text()) if target.exists() else None
    data=generate(repo,release,Path(sys.argv[2]),old)
    target.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n')
