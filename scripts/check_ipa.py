"""Run update.py's release checks against a locally built IPA before it is published."""
import json, os, sys, zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from update import generate

ipa = Path(sys.argv[1])
version = sys.argv[2]
# XcodeGen must copy the offline calculator into the app bundle.
with zipfile.ZipFile(ipa) as archive:
    if not any(name.endswith('.app/wonderpick.html') for name in archive.namelist()):
        raise SystemExit('Missing bundled Wonder Pick calculator')
repo = os.environ.get('GITHUB_REPOSITORY', 'horridalex/PocketBinder')
tag = 'v' + version
release = dict(tag_name=tag, draft=False, prerelease=False, published_at='2000-01-01T00:00:00Z', body='check',
               assets=[dict(name=ipa.name, size=ipa.stat().st_size,
                            browser_download_url=f'https://github.com/{repo}/releases/download/{tag}/{ipa.name}')])
feed = generate(repo, release, ipa, None)
print(json.dumps(feed['apps'][0]['versions'][0], ensure_ascii=False, indent=2))
