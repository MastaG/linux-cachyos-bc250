#!/usr/bin/env python3
"""Drop stale checksums an upstream PKGBUILD left behind.

Upstream sometimes removes a source and forgets its checksum (CachyOS mesa
6a703387, 2026-12-13: 36 sources, 37 sha256sums and b2sums). makepkg then stops
with "Integrity checks (sha256) differ in size from the source array" before it
builds anything.

A GitLab merge request's .patch URL is not a fixed file: it serves the MR's
current state, so a force-push there breaks the checksum (CachyOS mesa,
MRs 47375/47376 rebased 2026-12-17). Such a source is downloaded once into the
build directory, where makepkg then takes it from, and its checksums are
pinned to that copy. Every other checked source must still match.

Usage: repair-pkgbuild-sums.py <build dir with PKGBUILD and its local sources>

When sha256sums has one or two entries more than source, this finds which
entries to drop by checking every source it can check: the files already in the
build directory, and plain patch URLs, which are small and are downloaded here.
Crates (static.crates.io, small) are downloaded too; the release tarball is not. It rewrites sha256sums and
b2sums only when exactly one choice makes every checked source match, and at
least three sources were checked. Otherwise it changes nothing and says so:
makepkg then fails as before, which is the safe outcome.

Exit status is 0 in all those cases; 2 for a usage or parse error.
"""
import hashlib
import itertools
import re
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

MAX_EXTRA = 2
MIN_CHECKED = 3
MAX_DOWNLOAD = 8 * 1024 * 1024
MUTABLE = re.compile(r'^https://gitlab\.[^/]+/.+/-/merge_requests/\d+\.patch$')


def bash_arrays(build_dir: Path):
    script = (
        'CARCH=x86_64; source ./PKGBUILD >/dev/null 2>&1; '
        'for a in source sha256sums b2sums; do declare -n r=$a; echo "@@$a"; '
        'printf "%s\\n" "${r[@]}"; done'
    )
    out = subprocess.run(['bash', '-c', script], cwd=build_dir, capture_output=True, text=True, check=True).stdout
    arrays, name = {}, None
    for line in out.split('\n'):
        if line.startswith('@@'):
            name = line[2:]
            arrays[name] = []
        elif name is not None and line != '':
            arrays[name].append(line)
    return arrays.get('source', []), arrays.get('sha256sums', []), arrays.get('b2sums', [])


def sha256_of(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def split_source(source: str):
    url = source.split('::', 1)[1] if '::' in source else source
    name = source.split('::', 1)[0] if '::' in source else source.rsplit('/', 1)[-1]
    return name, url


def is_mutable(source: str) -> bool:
    return bool(MUTABLE.match(split_source(source)[1]))


def fetch(url: str):
    try:
        with urllib.request.urlopen(url, timeout=60) as resp:
            data = resp.read(MAX_DOWNLOAD + 1)
    except OSError as exc:
        print(f'repair-pkgbuild-sums: could not fetch {url}: {exc}', file=sys.stderr)
        return None
    return None if len(data) > MAX_DOWNLOAD else data


def known_hash(build_dir: Path, source: str, tmp: Path):
    """sha256 of a source that can be checked here, or None."""
    name, url = split_source(source)
    local = build_dir / name
    if '://' not in url:
        return sha256_of(local.read_bytes()) if local.is_file() else None
    if local.is_file():
        return sha256_of(local.read_bytes())
    if not (re.search(r'\.(patch|diff)$', url) or url.startswith('https://static.crates.io/')):
        return None  # the release tarball: too large, and not needed to decide
    data = fetch(url)
    if data is None:
        return None
    (tmp / name).write_bytes(data)
    return sha256_of(data)


def drop_entries(text: str, array: str, indices) -> str:
    """Remove the quoted entries at `indices` from the first `array=(...)` block."""
    m = re.search(r'^' + array + r'=\((.*?)\)', text, re.S | re.M)
    if not m:
        raise ValueError(f'no {array}=(...) block')
    entries = list(re.finditer(r"'[^']*'|\"[^\"]*\"", m.group(1)))
    body = m.group(1)
    for i in sorted(indices, reverse=True):
        e = entries[i]
        start, end = e.span()
        # take the entry's line break and indentation with it
        while end < len(body) and body[end] in ' \t':
            end += 1
        if end < len(body) and body[end] == '\n':
            end += 1
            while end < len(body) and body[end] in ' \t':
                end += 1
        body = body[:start] + body[end:]
    return text[:m.start(1)] + body.rstrip() + text[m.end(1):]


def set_block(text: str, array: str, values) -> str:
    """Replace the first `array=(...)` block with `values`, one quoted entry a line."""
    m = re.search(r'^' + array + r'=\((.*?)\)', text, re.S | re.M)
    if not m:
        raise ValueError(f'no {array}=(...) block')
    pad = '\n' + ' ' * (len(array) + 2)
    body = "'" + ("'" + pad + "'").join(values) + "'"
    return text[:m.start(1)] + body + text[m.end(1):]


def pin_mutable(build_dir: Path, sources, sha, b2):
    """Download each mutable source whose checksum no longer matches into the build directory and pin its
    checksums to that copy. Returns (sha, b2, names of the re-pinned sources), or None when one cannot be fetched."""
    sha, b2, pinned = list(sha), list(b2), []
    for i, source in enumerate(sources):
        if not is_mutable(source):
            continue
        name, url = split_source(source)
        local = build_dir / name
        data = local.read_bytes() if local.is_file() else fetch(url)
        if data is None:
            return None
        if sha256_of(data) == sha[i]:
            continue
        local.write_bytes(data)
        sha[i] = sha256_of(data)
        if b2:
            b2[i] = hashlib.blake2b(data).hexdigest()
        pinned.append(f'{name} -> {sha[i][:16]}...')
    return sha, b2, pinned


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    build_dir = Path(sys.argv[1])
    pkgbuild = build_dir / 'PKGBUILD'
    sources, sha, b2 = bash_arrays(build_dir)
    extra = len(sha) - len(sources)
    mutable = [i for i, s in enumerate(sources) if is_mutable(s)]
    if extra == 0 and not mutable:
        return 0
    if extra < 0 or extra > MAX_EXTRA or (b2 and len(b2) != len(sha)):
        print(f'repair-pkgbuild-sums: {len(sources)} sources, {len(sha)} sha256sums, {len(b2)} b2sums: '
              'not a case this repairs, PKGBUILD left as it is', file=sys.stderr)
        return 0
    if extra == 0:
        # Balanced: only the mutable sources can need a new pin.
        res = pin_mutable(build_dir, sources, sha, b2)
        if res is None:
            print('repair-pkgbuild-sums: a merge-request patch could not be fetched, PKGBUILD left as it is',
                  file=sys.stderr)
            return 0
        new_sha, new_b2, pinned = res
        if pinned:
            text = set_block(pkgbuild.read_text(encoding='utf-8'), 'sha256sums', new_sha)
            if b2:
                text = set_block(text, 'b2sums', new_b2)
            pkgbuild.write_text(text, encoding='utf-8', newline='\n')
            print('==> WARNING: merge-request patch(es) changed upstream, pinned to the copy in the build '
                  'directory: ' + ', '.join(pinned))
        return 0
    with tempfile.TemporaryDirectory() as tmpname:
        hashes = [None if i in mutable else known_hash(build_dir, s, Path(tmpname)) for i, s in enumerate(sources)]
    checked = [i for i, h in enumerate(hashes) if h is not None]
    if len(checked) < MIN_CHECKED:
        print(f'repair-pkgbuild-sums: only {len(checked)} sources could be checked, PKGBUILD left as it is',
              file=sys.stderr)
        return 0
    good = []
    for drop in itertools.combinations(range(len(sha)), extra):
        kept = [s for i, s in enumerate(sha) if i not in drop]
        if all(kept[i] == hashes[i] for i in checked):
            good.append(drop)
    # Several drops can fit when they differ only in entries of mutable sources, which are pinned anew
    # below anyway: those end in the same arrays. Only the checksums kept for fixed sources decide.
    outcomes = {tuple('*' if i in mutable else s for i, s in enumerate(x for j, x in enumerate(sha) if j not in d))
                for d in good}
    if len(outcomes) != 1:
        print(f'repair-pkgbuild-sums: {len(good)} ways to drop {extra} checksum(s) fit the {len(checked)} checked '
              'sources, PKGBUILD left as it is', file=sys.stderr)
        return 0
    drop = good[0]
    kept_sha = [s for i, s in enumerate(sha) if i not in drop]
    kept_b2 = [s for i, s in enumerate(b2) if i not in drop]
    pinned = []
    if mutable:
        res = pin_mutable(build_dir, sources, kept_sha, kept_b2)
        if res is None:
            print('repair-pkgbuild-sums: a merge-request patch could not be fetched, PKGBUILD left as it is',
                  file=sys.stderr)
            return 0
        kept_sha, kept_b2, pinned = res
    text = pkgbuild.read_text(encoding='utf-8')
    if pinned:
        text = set_block(text, 'sha256sums', kept_sha)
        if b2:
            text = set_block(text, 'b2sums', kept_b2)
    else:
        text = drop_entries(text, 'sha256sums', drop)
        if b2:
            text = drop_entries(text, 'b2sums', drop)
    pkgbuild.write_text(text, encoding='utf-8', newline='\n')
    new_sources, new_sha, new_b2 = bash_arrays(build_dir)
    if len(new_sha) != len(new_sources) or (b2 and len(new_b2) != len(new_sources)):
        print('repair-pkgbuild-sums: rewrite did not balance the arrays', file=sys.stderr)
        return 2
    print(f'==> WARNING: upstream PKGBUILD had {extra} stale checksum(s); dropped entry '
          f'{", ".join(str(i + 1) for i in drop)} of sha256sums and b2sums '
          f'({sha[drop[0]][:16]}...), decided by {len(checked)} checked sources')
    if pinned:
        print('==> WARNING: merge-request patch(es) changed upstream, pinned to the copy in the build '
              'directory: ' + ', '.join(pinned))
    return 0


if __name__ == '__main__':
    sys.exit(main())
