"""Fetch one immutable public Actions artifact and verify its run and archive digest."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import tempfile
import zipfile


def api(path):
    return json.loads(subprocess.check_output(['gh', 'api', path]))


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def fetch(pin, target):
    repo = pin['repository']
    if repo not in {'winforms', 'runtime'}:
        raise ValueError(f'Unexpected component {repo}')
    if not re.fullmatch('[a-f0-9]{40}', pin['sha']) or not re.fullmatch('[a-f0-9]{64}', pin['sha256']):
        raise ValueError('Expected immutable source and archive digests')
    prefix = f'repos/marius-bughiu/{repo}/actions'
    run = api(f"{prefix}/runs/{int(pin['run'])}")
    artifact = api(f"{prefix}/artifacts/{int(pin['id'])}")
    if (run['head_sha'] != pin['sha'] or run['conclusion'] != 'success' or
            run['head_repository']['full_name'].lower() != f'marius-bughiu/{repo}'.lower() or
            artifact['workflow_run']['id'] != run['id'] or artifact['name'] != pin['name'] or
            artifact['expired'] or artifact['digest'] != 'sha256:' + pin['sha256']):
        raise ValueError(f'Candidate run, name, or digest disagrees with {repo} pin')
    target.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory() as temp:
        archive = Path(temp) / 'candidate.zip'
        with archive.open('wb') as out:
            subprocess.run(['gh', 'api', f"{prefix}/artifacts/{artifact['id']}/zip"], stdout=out, check=True)
        if sha256(archive) != pin['sha256']:
            raise ValueError(f'{repo} downloaded archive digest disagrees with pin')
        with zipfile.ZipFile(archive) as z:
            seen = set()
            for entry in z.infolist():
                path = PurePosixPath(entry.filename)
                key = str(path).lower()
                if path.is_absolute() or '..' in path.parts or re.search(r'[\\:]',entry.filename) or key in seen:
                    raise ValueError('Invalid or duplicate Actions archive path')
                seen.add(key)
            z.extractall(target)
    print(f"Verified {repo}@{pin['sha']} run {run['id']} artifact {artifact['id']} {artifact['digest']}", flush=True)


if __name__ == '__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('pins',type=Path); cli.add_argument('key'); cli.add_argument('target',type=Path)
    args=cli.parse_args()
    fetch(json.loads(args.pins.read_text())[args.key],args.target)
