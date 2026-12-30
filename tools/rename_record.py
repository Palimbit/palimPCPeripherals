# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Follow the reviewed-hash chain across the 2026-11-19 identifier rename.

Earlier intake and maintenance records keep their original paths and hashes.
This module maps such an entry to the current file and proves that every
mechanically renamed file differs from its predecessor only by the recorded
identifier substitutions. No hardware access.
"""
import hashlib,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
RECORD=ROOT/'verification/rename-20261119.json'
# Additive maintenance manifests that apply after the rename, oldest first.
LATER=['verification/maintenance-20261119.json','verification/fdc-intake-20261120.json','verification/fdc-80-cylinders-20261120.json','verification/wd37c65-20261121.json','verification/wd37c65-clock-hz-20261122.json','verification/pic8259-cascade-20261123.json','verification/dma8237-at-20261123.json','verification/pit8254-20261123.json','verification/ata-disk-20261124.json','verification/wd37c65-datasheet-20261124.json','verification/game-adapter-20261124.json','verification/ns16450-20261124.json','verification/printer-adapter-20261124.json','verification/vl16c451-20261124.json','verification/wd37c65-reset-poll-20261124.json','verification/wd37c65-dchg-20261125.json','verification/ds1287-20261126.json','verification/wd37c65-tc-rest-20261203.json','verification/mpu401-uart-20261211.json','verification/fdc-fast-20261214.json','verification/fdc-no-drive-20261215.json','verification/fdc-b40-20261215.json','verification/cleanup-20261217.json','verification/origin-license-20261219.json','verification/dma8237-compact-20261222.json','verification/compact-devices-20261222.json','verification/dma-pair-ram-20261222.json','verification/mcs51-20261222.json','verification/release-0100-20261224.json','verification/fdc-seek-delay-20261224.json','verification/ds1287-uip-after-set-20261224.json','verification/fdc765-refused-seek-20261224.json','verification/at-pic-compact-poll-20261224.json','verification/fdc-eot-20261224.json','verification/battery-file-20261225.json','verification/battery-time-20261225.json','verification/tools-verilator-20261225.json','verification/isa-mpu401-decode-20261224.json','verification/rtc146818-time-base-20261224.json','verification/wd37c65-head-load-20261224.json','verification/wd37c65-one-sense-20261225.json','verification/at-pic-compact-special-mask-20261225.json','verification/at-pic-compact-poll-int-20261225.json','verification/pic8259-special-mask-poll-int-20261225.json']
def later(path,expected):
    """Continue a current path/hash through the later maintenance manifests."""
    for name in LATER:
        change=json.loads((ROOT/name).read_text(encoding='utf-8'))['changes'].get(path)
        if change:
            if change['before_sha256']!=expected:raise ValueError('Maintenance does not continue reviewed hash: '+path)
            expected=change['after_sha256']
    return expected
def digest(data):return hashlib.sha256(data).hexdigest()
def load():return json.loads(RECORD.read_text(encoding='utf-8'))
def follow(path,expected,record=None):
    """Return the current (path, sha256) for an earlier reviewed path/hash."""
    record=record or load()
    for current,item in record['files'].items():
        if item['previous_path']!=path:continue
        if expected!=item['before_sha256']:raise ValueError('Rename record does not continue reviewed hash: '+path)
        return current,later(current,item['after_sha256'])
    return path,later(path,expected)
def restore(data,record,license_header=False):
    """Undo the recorded substitutions, yielding the pre-rename bytes.

    Files that already carried the GPL-3.0-or-later header only had their
    identifiers renamed; the license substitution is undone only for files
    recorded as having had the placeholder header.
    """
    subs=record['substitutions']+(record['license_substitution'] if license_header else [])
    for old,new in reversed(subs):data=data.replace(new.encode(),old.encode())
    return data
def verify(record=None):
    record=record or load();mechanical=0
    for current,item in record['files'].items():
        p=Path(current)
        if p.is_absolute() or '..' in p.parts:raise ValueError('Non-relative rename path')
        data=(ROOT/p).read_bytes()
        final=later(current,item['after_sha256'])
        if digest(data)!=final:raise ValueError('Renamed source changed: '+current)
        if final!=item['after_sha256']:continue
        if item['previous_path']!=current and (ROOT/item['previous_path']).exists():
            raise ValueError('Superseded path still present: '+item['previous_path'])
        if item['kind'] in ('identifier-substitution','license-header-substitution'):
            if digest(restore(data,record,item['kind']=='license-header-substitution'))!=item['before_sha256']:
                raise ValueError('Not a pure identifier substitution: '+current)
            mechanical+=1
    for name,item in record['removed'].items():
        if (ROOT/name).exists():raise ValueError('Removed file still present: '+name)
    edited=0
    for name,expected in record['historical_records_sha256'].items():
        # A later manifest may correct a historical record; it must start
        # from the recorded hash.
        final=later(name,expected);edited+=final!=expected
        if digest((ROOT/name).read_bytes())!=final:raise ValueError('Historical record changed: '+name)
    return {'files':len(record['files']),'identifier_substitution_proven':mechanical,
            'historical_records_unchanged':len(record['historical_records_sha256'])-edited,
            'historical_records_edited_by_later_manifest':edited}
if __name__=='__main__':print(json.dumps(dict(verify(),passed=True)))
